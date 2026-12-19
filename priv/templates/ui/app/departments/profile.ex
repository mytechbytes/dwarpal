defmodule @@APP_MODULE@@.Departments.Profile do
  @moduledoc """
  A person's place in a workspace, for their own profile: the departments they
  are in with their role in each, who they report to, and the reporting line
  around them: everyone above them up to the top, and everyone below them.

  Peers and other branches are left out on purpose: it is the line through the
  person, not the whole organisation.

  Part of your application: edit it freely.
  """
  alias Dwarpal.Scope
  alias @@APP_MODULE@@.Departments.{Members, Reporting}

  # How many people below someone are listed before the rest are only counted.
  @max_below 100

  @type row :: %{
          person: @@APP_MODULE@@.Departments.Person.t(),
          depth: non_neg_integer(),
          kind: :above | :you | :below,
          department: @@APP_MODULE@@.Departments.Department.t() | nil
        }

  @type t :: %{
          departments: [@@APP_MODULE@@.Departments.Member.t()],
          manager: @@APP_MODULE@@.Departments.Person.t() | nil,
          outline: [row()],
          more: non_neg_integer()
        }

  @doc """
  The profile of `user_id` in the workspace of `scope`, or `nil` when they are in
  no department, have no manager and no one reports to them.
  """
  @spec for_user(Scope.t(), Ecto.UUID.t()) :: t() | nil
  def for_user(%Scope{} = scope, user_id) do
    people = Reporting.people(scope)
    by_user = Map.new(people, &{&1.user_id, &1})

    with %{} = me <- by_user[user_id] do
      by_id = Map.new(people, &{&1.id, &1})
      by_manager = Enum.group_by(people, & &1.manager_membership_id)
      primaries = Members.primaries(scope)
      departments = Members.for_user(scope, user_id)

      above = above(by_id, me, [])
      all_below = below(by_manager, me.id, 1, MapSet.new([me.id]))
      below = Enum.take(all_below, @max_below)

      if departments == [] and above == [] and below == [] do
        nil
      else
        %{
          departments: departments,
          manager: List.first(Enum.reverse(above)),
          outline: outline(above, me, below, primaries),
          more: length(all_below) - length(below)
        }
      end
    else
      _ -> nil
    end
  end

  # The people above, top of the line first.
  defp above(by_id, person, acc) do
    case by_id[person.manager_membership_id] do
      nil -> acc
      manager -> if manager in acc, do: acc, else: above(by_id, manager, [manager | acc])
    end
  end

  # Everyone below as `{person, depth}`, depth first, each person followed by
  # their own reports. `seen` guards against a loop the database should refuse.
  defp below(by_manager, id, depth, seen) do
    by_manager
    |> Map.get(id, [])
    |> Enum.sort_by(&String.downcase(name(&1)))
    |> Enum.flat_map(fn person ->
      if MapSet.member?(seen, person.id) do
        []
      else
        [{person, depth} | below(by_manager, person.id, depth + 1, MapSet.put(seen, person.id))]
      end
    end)
  end

  defp outline(above, me, below, primaries) do
    top = for {person, depth} <- Enum.with_index(above), do: row(person, depth, :above, primaries)
    depth = length(above)

    top ++
      [row(me, depth, :you, primaries)] ++
      for {person, offset} <- below, do: row(person, depth + offset, :below, primaries)
  end

  defp row(person, depth, kind, primaries) do
    %{
      person: person,
      depth: depth,
      kind: kind,
      department: with(%{department: d} <- primaries[person.user_id], do: d)
    }
  end

  @doc "The name to show for a person: their name, else their email."
  def name(%{user: %{name: name}}) when is_binary(name) and name != "", do: name
  def name(%{user: %{email: email}}), do: email
end
