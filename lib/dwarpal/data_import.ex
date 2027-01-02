defmodule Dwarpal.DataImport do
  @moduledoc """
  Adds the rows of a CSV or Excel file to a workspace.

  The first row names the columns; the order does not matter and other columns
  are ignored, so a downloaded list can be edited and imported again.

  | List | Columns |
  | --- | --- |
  | `members` | `email`, `name`, `roles`, `sign_in` |
  | `invitations` | `email`, `roles` |
  | `departments` | `name`, `code`, `parent` (a code or a name) |
  | `department_members` | `email`, `role`, `primary`, `department` |
  | `roles` | `name`, `permissions` |

  Several roles or permissions in one cell are separated by `;`, `,` or spaces.

  An import only adds. A row for something that is already there is reported and
  left as it is. Each row stands on its own: a bad one never stops the others.

  In a `members` file, a row with an email invites that person. A row without an
  email, or with `sign_in` set to `no`, adds someone who does not sign in.
  """

  alias Dwarpal.{DataTransfer, Departments, Invitations, Members, Roles, Scope, Tabular}

  @columns %{
    "members" => ~w(email name roles sign_in),
    "invitations" => ~w(email roles),
    "departments" => ~w(name code parent),
    "department_members" => ~w(email role primary department),
    "roles" => ~w(name permissions)
  }

  # A column without which no row can be read.
  @required %{
    "members" => ~w(email name),
    "invitations" => ~w(email),
    "departments" => ~w(name),
    "department_members" => ~w(email role),
    "roles" => ~w(name)
  }

  @type row_result :: %{line: pos_integer(), label: String.t(), result: {:ok | :error, term()}}

  @doc "The columns a file for the list may have, as its template."
  @spec columns(String.t()) :: [String.t()]
  def columns(list), do: Map.fetch!(@columns, list)

  @doc """
  Imports `file`, a CSV or Excel binary, into the list.

  Options: `:url_fun`, which turns an invitation token into its link (needed by
  `members` and `invitations`), and `:department_id` (needed by
  `department_members`).

  Needs the list's import permission (`Dwarpal.DataTransfer`), and raises
  `Dwarpal.ForbiddenError` without it. Returns `{:ok, results}`, a report in
  file order, or `{:error, reason}` when nothing was imported: `:unreadable`,
  `:too_large`, `:too_many_rows`, `:no_rows`, `{:missing_columns, names}`, or
  what the whole batch of invitations was refused for.
  """
  @spec run(Scope.t(), String.t(), :csv | :xlsx, binary(), keyword()) ::
          {:ok, [row_result()]} | {:error, term()}
  def run(%Scope{} = scope, list, format, file, opts \\ []) do
    DataTransfer.authorize_import!(scope, list)

    with {:ok, rows} <- Tabular.read(format, file),
         {:ok, records} <- records(list, rows),
         {:ok, results} <- import_records(list, scope, records, opts) do
      created = Enum.count(results, &match?({:ok, _}, &1.result))

      DataTransfer.audit(scope, "data.imported", list, %{
        created: created,
        failed: length(results) - created
      })

      {:ok, results}
    end
  end

  # Each row under the header as `{line, %{"column" => value}}`.
  defp records(_list, []), do: {:error, :no_rows}

  defp records(list, [{_line, header} | rows]) do
    header = Enum.map(header, &(&1 |> String.downcase() |> String.replace(" ", "_")))
    known = columns(list)
    # For members, either column is enough; elsewhere each one is needed.
    required = Map.fetch!(@required, list)

    missing =
      if list == "members",
        do: if(Enum.any?(required, &(&1 in header)), do: [], else: required),
        else: required -- header

    cond do
      missing != [] ->
        {:error, {:missing_columns, missing}}

      rows == [] ->
        {:error, :no_rows}

      true ->
        {:ok,
         for {line, cells} <- rows do
           record =
             header
             |> Enum.zip(cells ++ List.duplicate("", length(header)))
             |> Enum.filter(fn {column, _} -> column in known end)
             |> Map.new()

           {line, record}
         end}
    end
  end

  ## Invitations and members

  defp import_records("invitations", scope, records, opts) do
    url_fun = Keyword.fetch!(opts, :url_fun)
    rows = for {line, r} <- records, do: {line, r["email"] || "", split(r["roles"])}

    with {:ok, results} <- Invitations.invite_rows(scope, rows, url_fun) do
      {:ok, Enum.map(results, &%{line: &1.line, label: &1.email, result: &1.result})}
    end
  end

  defp import_records("members", scope, records, opts) do
    url_fun = Keyword.fetch!(opts, :url_fun)
    {invite, add} = Enum.split_with(records, fn {_line, r} -> invite?(r) end)

    rows =
      for {line, r} <- invite do
        roles = split(r["roles"])
        {line, r["email"], if(roles == [], do: ["member"], else: roles)}
      end

    invited =
      if rows == [], do: {:ok, []}, else: Invitations.invite_rows(scope, rows, url_fun)

    with {:ok, invited} <- invited do
      invited = Enum.map(invited, &%{line: &1.line, label: &1.email, result: &1.result})

      {added, _known} =
        Enum.map_reduce(add, known_people(scope), fn {line, r}, known ->
          {result, known} = add_person(scope, r, known)
          {%{line: line, label: label(r), result: result}, known}
        end)

      {:ok, Enum.sort_by(invited ++ added, & &1.line)}
    end
  end

  ## Departments

  defp import_records("departments", scope, records, _opts) do
    existing = Departments.list(scope, status: :all)

    {results, _all} =
      Enum.map_reduce(records, existing, fn {line, r}, all ->
        {result, all} = add_department(scope, r, all)
        {%{line: line, label: r["name"], result: result}, all}
      end)

    {:ok, results}
  end

  defp import_records("department_members", scope, records, opts) do
    department_id = Keyword.fetch!(opts, :department_id)

    with {:ok, department} <- Departments.get(scope, department_id) do
      people =
        for member <- Members.list(scope),
            email <- [member.user.email, member.user.contact_email],
            email not in [nil, ""],
            into: %{},
            do: {String.downcase(email), member.user_id}

      roles =
        for role <- Departments.Roles.list(scope, department.id),
            into: %{},
            do: {String.downcase(role.name), role.id}

      results =
        for {line, r} <- records do
          %{
            line: line,
            label: r["email"],
            result: add_to_department(scope, department, r, people, roles)
          }
        end

      {:ok, results}
    end
  end

  ## Custom roles

  defp import_records("roles", scope, records, _opts) do
    results =
      for {line, r} <- records do
        attrs = %{"name" => r["name"], "permissions" => split(r["permissions"])}
        %{line: line, label: r["name"], result: Roles.create(scope, attrs)}
      end

    {:ok, results}
  end

  defp split(value), do: value |> to_string() |> String.split([";", ",", " "], trim: true)

  defp truthy?(value), do: String.downcase(to_string(value)) in ~w(yes true 1 y)
  defp falsy?(value), do: String.downcase(to_string(value)) in ~w(no false 0 n)

  defp invite?(record), do: record["email"] not in [nil, ""] and not falsy?(record["sign_in"])

  defp label(record) do
    case record["name"] do
      name when name in [nil, ""] -> record["email"] || ""
      name -> name
    end
  end

  # The emails of everyone, and the names of those who have none.
  defp known_people(scope) do
    for member <- Members.list(scope), into: MapSet.new() do
      case member.user.email || member.user.contact_email do
        email when email in [nil, ""] -> {:name, String.downcase(member.user.name || "")}
        email -> {:email, String.downcase(email)}
      end
    end
  end

  defp add_person(scope, record, known) do
    key =
      case record["email"] do
        email when email in [nil, ""] -> {:name, String.downcase(record["name"] || "")}
        email -> {:email, String.downcase(email)}
      end

    if MapSet.member?(known, key) do
      {{:error, :already_exists}, known}
    else
      attrs = %{
        "name" => record["name"],
        "email" => record["email"],
        "roles" => split(record["roles"])
      }

      case Members.create_person(scope, attrs) do
        {:ok, member} -> {{:ok, member}, MapSet.put(known, key)}
        error -> {error, known}
      end
    end
  end

  defp add_department(scope, record, all) do
    with {:ok, parent_id} <- parent_id(all, record["parent"]),
         :ok <- new_department(all, record, parent_id),
         {:ok, department} <-
           Departments.create(scope, %{
             "name" => record["name"],
             "code" => record["code"],
             "parent_id" => parent_id
           }) do
      {{:ok, department}, [department | all]}
    else
      error -> {error, all}
    end
  end

  defp parent_id(_all, value) when value in [nil, ""], do: {:ok, nil}

  defp parent_id(all, value) do
    wanted = String.downcase(value)

    case Enum.find(all, &same?(&1.code, wanted)) || Enum.find(all, &same?(&1.name, wanted)) do
      nil -> {:error, :unknown_parent}
      parent -> {:ok, parent.id}
    end
  end

  defp new_department(all, record, parent_id) do
    code = String.downcase(record["code"] || "")
    name = String.downcase(record["name"] || "")

    taken? =
      Enum.any?(all, fn d ->
        (code != "" and same?(d.code, code)) or (d.parent_id == parent_id and same?(d.name, name))
      end)

    if taken?, do: {:error, :already_exists}, else: :ok
  end

  defp same?(nil, _wanted), do: false
  defp same?(value, wanted), do: String.downcase(value) == wanted

  defp add_to_department(scope, department, record, people, roles) do
    wanted = String.downcase(record["department"] || "")
    user_id = people[String.downcase(record["email"] || "")]
    role_id = roles[String.downcase(record["role"] || "")]

    cond do
      wanted != "" and not same?(department.name, wanted) ->
        {:error, :other_department}

      is_nil(user_id) ->
        {:error, :not_a_member}

      is_nil(role_id) ->
        {:error, :unknown_role}

      true ->
        Departments.Members.add(scope, department.id, user_id, role_id,
          primary: truthy?(record["primary"])
        )
    end
  end
end
