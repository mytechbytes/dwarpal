defmodule Dwarpal.Notifications do
  @moduledoc """
  In-app notifications, with an optional email per kind.

  Declare the kinds your app sends:

      config :dwarpal,
        notifications: [
          kinds: [
            sla_breach: [name: "SLA breach", email: true],
            security: [name: "Security", email: true, required: true]
          ]
        ]

  Then send one, inside the transaction that makes the change it reports, so a
  rolled-back change notifies nobody (NT-03):

      Dwarpal.Notifications.notify(user, :sla_breach, %{
        title: "Ticket #12 is overdue",
        path: "/tickets/12"
      })

  `recipients` is a user, a list of users, `{:members, workspace, permission}`
  or `{:platform, permission}`. The attributes are `:title` (required), `:body`,
  `:path`, `:data` and `:workspace`; pass a function of the user instead of a
  map to write the text in their language (it runs with the Gettext locale set).

  A link kept in `:path` goes stale when a workspace changes its slug. Give the
  kind a builder instead, called with the notification and its workspace (or
  `nil`) when the link is shown or emailed:

      kinds: [ticket: [name: "Tickets", path: {MyApp.Links, :ticket, []}]]

      def ticket(note, workspace),
        do: Dwarpal.Workspaces.path(workspace, "/tickets/\#{note.data["ticket_id"]}")

  `list/2` and `get/2` return notifications with `path` already built.

  Emails go through Oban, with retries, when it is running; otherwise through a
  background task, with none. Open pages update the unread count over the
  `pubsub` server (NT-07).
  """

  import Ecto.Query

  alias Dwarpal.Accounts.User
  alias Dwarpal.Notifications.{Delivery, Notification, Preference}
  alias Dwarpal.{Permissions, Roles, Tenant}
  alias Dwarpal.Workspaces.{Membership, Resolver, Workspace}

  @type recipients ::
          User.t()
          | [User.t()]
          | {:members, Workspace.t(), String.t()}
          | {:platform, String.t()}

  defp repo, do: Dwarpal.Config.get(:repo)

  @doc "The declared kinds as `{id, [name:, email:, required:]}`."
  @spec kinds() :: keyword()
  def kinds, do: Dwarpal.Config.get([:notifications, :kinds])

  @doc "True when at least one kind is declared."
  @spec enabled?() :: boolean()
  def enabled?, do: kinds() != []

  @doc """
  Writes a notification for each recipient (NT-02) and returns
  `{:ok, notifications}`. Raises `ArgumentError` on an undeclared kind.
  """
  @spec notify(recipients(), atom() | String.t(), map() | (User.t() -> map())) ::
          {:ok, [Notification.t()]}
  def notify(recipients, kind, attrs) do
    {kind, opts} = kind!(kind)
    in_transaction? = repo().in_transaction?()
    now = DateTime.utc_now()

    rows =
      for user <- resolve(recipients) do
        values = values(attrs, user)
        row(user, kind, values, values[:workspace] || workspace_of(recipients), now)
      end

    email_ids = email_ids(rows, kind, opts)

    unsent =
      Tenant.system(fn ->
        repo().insert_all(Notification, rows)
        Delivery.queue(email_ids)
      end)

    if rows != [], do: Delivery.deliver(rows, unsent, in_transaction?)

    {:ok, Enum.map(rows, &struct(Notification, &1))}
  end

  # `path/1`, on the workspace's own host when the resolver gives it one, for an
  # email or the account's own list of notifications.
  @doc false
  def link(%Notification{} = note) do
    case path(note) do
      "/" <> rest = path ->
        # "//host" is already an address, and is left as it is.
        if String.starts_with?(rest, "/"), do: path, else: origin(note.workspace_id) <> path

      other ->
        other
    end
  end

  defp origin(nil), do: ""

  defp origin(workspace_id) do
    resolver = Resolver.current()

    case Tenant.system(fn -> repo().get(Workspace, workspace_id) end) do
      nil -> ""
      workspace -> Resolver.origin(resolver, workspace) || ""
    end
  end

  @doc "Where a notification leads: its kind's builder, else the path kept with it."
  @spec path(Notification.t()) :: String.t() | nil
  def path(%Notification{} = note), do: hd(with_paths([note])).path

  @doc """
  Writes a notification that was made elsewhere, for a migration script: nobody
  is emailed and no page is told. `attrs` are those of `notify/3`, with
  `:inserted_at` and `:read_at` to keep.
  """
  @spec import_notification(User.t(), atom() | String.t(), map()) :: {:ok, Notification.t()}
  def import_notification(%User{} = user, kind, attrs) do
    {kind, _opts} = kind!(kind)

    row = %{
      row(user, kind, attrs, attrs[:workspace], usec(attrs[:inserted_at] || DateTime.utc_now()))
      | read_at: attrs[:read_at] && DateTime.truncate(attrs[:read_at], :second)
    }

    Tenant.system(fn -> repo().insert_all(Notification, [row]) end)
    {:ok, struct(Notification, row)}
  end

  defp row(user, kind, values, workspace, now) do
    %{
      id: Ecto.UUID.generate(),
      user_id: user.id,
      workspace_id: id(workspace),
      kind: kind,
      title: Map.fetch!(values, :title),
      body: values[:body],
      path: values[:path],
      data: values[:data] |> Kernel.||(%{}) |> Jason.encode!() |> Jason.decode!(),
      read_at: nil,
      inserted_at: now
    }
  end

  defp usec(%DateTime{microsecond: {value, _}} = at), do: %{at | microsecond: {value, 6}}

  defp with_paths(notes) do
    builders =
      for {id, opts} <- kinds(),
          builder = opts[:path],
          into: %{},
          do: {Atom.to_string(id), builder}

    case Enum.filter(notes, &builders[&1.kind]) do
      [] ->
        notes

      built ->
        ids = built |> Enum.map(& &1.workspace_id) |> Enum.reject(&is_nil/1) |> Enum.uniq()

        workspaces =
          Tenant.system(fn -> repo().all(from w in Workspace, where: w.id in ^ids) end)
          |> Map.new(&{&1.id, &1})

        Enum.map(notes, fn note ->
          case builders[note.kind] do
            {module, function, args} ->
              workspace = workspaces[note.workspace_id]
              %{note | path: apply(module, function, [note, workspace | args])}

            nil ->
              note
          end
        end)
    end
  end

  @doc """
  The person's notifications, newest first (NT-04). Options: `:workspace` (only
  that one), `:unread` (only unread), `:limit` (default 50), `:offset`.
  """
  @spec list(User.t(), keyword()) :: [Notification.t()]
  def list(%User{} = user, opts \\ []) do
    Tenant.system(fn ->
      user
      |> query(opts)
      |> order_by([n], desc: n.inserted_at, desc: n.id)
      |> limit(^Keyword.get(opts, :limit, 50))
      |> offset(^Keyword.get(opts, :offset, 0))
      |> repo().all()
    end)
    |> with_paths()
  end

  @doc "How many match, for paging. Same filters as `list/2`."
  @spec count(User.t(), keyword()) :: non_neg_integer()
  def count(%User{} = user, opts \\ []) do
    Tenant.system(fn -> user |> query(opts) |> repo().aggregate(:count) end)
  end

  @doc "How many are unread. `:workspace` limits it to one."
  @spec unread_count(User.t(), keyword()) :: non_neg_integer()
  def unread_count(%User{} = user, opts \\ []), do: count(user, Keyword.put(opts, :unread, true))

  @doc "One of the person's own notifications, or `nil`."
  @spec get(User.t(), String.t()) :: Notification.t() | nil
  def get(%User{} = user, id) do
    with {:ok, id} <- Ecto.UUID.cast(id) do
      note = Tenant.system(fn -> user |> query([]) |> where(id: ^id) |> repo().one() end)
      note && hd(with_paths([note]))
    else
      :error -> nil
    end
  end

  @doc "Marks one of the person's own notifications read."
  @spec mark_read(User.t(), String.t()) :: :ok | {:error, :not_found}
  def mark_read(%User{} = user, id) do
    case get(user, id) do
      nil ->
        {:error, :not_found}

      note ->
        _ = if is_nil(note.read_at), do: read(user, where(query(user, []), id: ^note.id))
        :ok
    end
  end

  @doc "Marks all of them read, or all of one `:workspace`'s. Returns how many."
  @spec mark_all_read(User.t(), keyword()) :: non_neg_integer()
  def mark_all_read(%User{} = user, opts \\ []),
    do: read(user, query(user, Keyword.put(opts, :unread, true)))

  @doc "Whether this person gets email for the kind."
  @spec email?(User.t(), atom() | String.t()) :: boolean()
  def email?(%User{id: user_id}, kind) do
    {kind, opts} = kind!(kind)

    cond do
      !opts[:email] -> false
      opts[:required] -> true
      true -> repo().get_by(Preference, user_id: user_id, kind: kind) |> wants_email?()
    end
  end

  @doc "Switches email for a kind on or off (NT-06). A required kind stays on."
  @spec set_email(User.t(), atom() | String.t(), boolean()) ::
          :ok | {:error, :required | :no_email}
  def set_email(%User{id: user_id}, kind, on?) when is_boolean(on?) do
    {kind, opts} = kind!(kind)

    cond do
      !opts[:email] ->
        {:error, :no_email}

      opts[:required] && !on? ->
        {:error, :required}

      true ->
        repo().insert!(%Preference{user_id: user_id, kind: kind, email: on?},
          on_conflict: [set: [email: on?]],
          conflict_target: [:user_id, :kind]
        )

        :ok
    end
  end

  @doc false
  # Read notifications past their retention (NT-09), for maintenance.
  def prune(days) do
    cutoff = DateTime.utc_now() |> DateTime.add(-days * 86_400, :second)

    {count, _} =
      Tenant.system(fn ->
        repo().delete_all(
          from n in Notification, where: not is_nil(n.read_at) and n.read_at < ^cutoff
        )
      end)

    count
  end

  @doc "Listens for changes to this person's notifications. No-op without `pubsub`."
  @spec subscribe(Ecto.UUID.t()) :: :ok
  def subscribe(user_id) do
    case Dwarpal.Config.get(:pubsub) do
      nil -> :ok
      server -> Phoenix.PubSub.subscribe(server, topic(user_id))
    end
  end

  @doc false
  def broadcast(user_id) do
    case Dwarpal.Config.get(:pubsub) do
      nil ->
        :ok

      server ->
        message = {:dwarpal, :notifications_changed, %{user_id: user_id}}
        Phoenix.PubSub.broadcast(server, topic(user_id), message)
    end
  end

  defp topic(user_id), do: "dwarpal:notifications:#{user_id}"

  defp read(user, query) do
    {count, _} =
      Tenant.system(fn -> repo().update_all(query, set: [read_at: DateTime.utc_now(:second)]) end)

    if count > 0, do: broadcast(user.id)
    count
  end

  defp query(%User{id: user_id}, opts) do
    Notification
    |> where([n], n.user_id == ^user_id)
    |> filter_workspace(opts[:workspace])
    |> filter_unread(opts[:unread])
  end

  defp filter_workspace(query, nil), do: query

  defp filter_workspace(query, workspace),
    do: where(query, [n], n.workspace_id == ^id(workspace))

  defp filter_unread(query, true), do: where(query, [n], is_nil(n.read_at))
  defp filter_unread(query, _), do: query

  # Sent by Dwarpal itself, so it works without being declared. It does not
  # turn the screens on.
  @built_in [
    plan_expiry: [name: "Plan expiry", email: true, required: true],
    api_token_reuse: [name: "Sign-in token reuse", email: true, required: true],
    webhook_disabled: [name: "Webhook switched off", email: true, required: true]
  ]

  defp kind!(kind) do
    name = to_string(kind)

    case Enum.find(kinds() ++ @built_in, fn {id, _} -> Atom.to_string(id) == name end) do
      {_, opts} -> {name, opts}
      nil -> raise ArgumentError, "undeclared notification kind: #{inspect(kind)}"
    end
  end

  defp resolve(%User{} = user), do: [user]
  defp resolve(users) when is_list(users), do: Enum.uniq_by(users, & &1.id)

  defp resolve({:members, %Workspace{} = workspace, permission}) do
    custom = Roles.permission_table(workspace.id)

    members =
      Tenant.system(fn ->
        Membership
        |> where([m], m.workspace_id == ^workspace.id and is_nil(m.login_disabled_at))
        |> preload(:user)
        |> repo().all()
      end)

    for %{user: user} = member <- members,
        permits?(Permissions.for_roles(Membership.all_roles(member), custom), permission),
        do: user
  end

  defp resolve({:platform, permission}) do
    users = repo().all(from u in User, where: fragment("cardinality(?) > 0", u.platform_roles))

    Enum.filter(
      users,
      &permits?(Permissions.for_platform_roles(&1.platform_roles), permission)
    )
  end

  defp permits?(:all, _permission), do: true
  defp permits?(permissions, permission), do: MapSet.member?(permissions, permission)

  defp workspace_of({:members, workspace, _}), do: workspace
  defp workspace_of(_), do: nil

  defp values(attrs, user) when is_function(attrs, 1),
    do: Dwarpal.Locale.with_locale(user.locale, fn -> attrs.(user) end)

  defp values(attrs, _user), do: attrs

  defp email_ids(rows, kind, opts) do
    if opts[:email] && Dwarpal.Config.get(:mailer) do
      off =
        if opts[:required] do
          MapSet.new()
        else
          ids = Enum.map(rows, & &1.user_id)

          from(p in Preference,
            where: p.kind == ^kind and p.user_id in ^ids and not p.email,
            select: p.user_id
          )
          |> repo().all()
          |> MapSet.new()
        end

      for row <- rows, not MapSet.member?(off, row.user_id), do: row.id
    else
      []
    end
  end

  defp wants_email?(nil), do: true
  defp wants_email?(%Preference{email: email}), do: email

  defp id(nil), do: nil
  defp id(%{id: id}), do: id
  defp id(id) when is_binary(id), do: id
end
