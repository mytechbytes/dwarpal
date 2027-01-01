defmodule Dwarpal.Workspaces do
  @moduledoc """
  Workspaces (tenants) and who belongs to them: creating, finding, switching
  and changing settings (WS-01 to WS-04, WS-07, WS-08).

  A user can belong to many workspaces. The workspace for a request is found
  from the URL slug (`/w/:slug` by default) with `load_scope/2`, which returns
  the user, workspace, membership and permissions as a `Dwarpal.Scope` in one
  query.
  """

  import Ecto.Query, warn: false
  require Logger

  alias Dwarpal.{Accounts, Callbacks, Scope, Tenant}
  alias Dwarpal.Accounts.User
  alias Dwarpal.Workspaces.{Membership, SlugRedirect, Workspace}

  defp repo, do: Dwarpal.Config.get(:repo)

  # Dwarpal's own tables are under row-level security (see `Dwarpal.Tenant`).
  # Resolving which workspaces a user may enter happens before any workspace is
  # chosen, so these queries run in the system context. They always filter by
  # user or slug themselves. Host callbacks run outside it.
  defp sys(fun) do
    Dwarpal.Tenancy.require_workspaces!()
    Tenant.system(fun)
  end

  # The owner role is required in config, and it is the creator's role.
  @owner_role "owner"

  ## Creating

  @doc """
  Creates a workspace. The creator becomes its owner (WS-01).

  A user must have a verified email before creating a workspace (ID-06), so an
  unverified user gets `{:error, :unconfirmed}`.
  """
  @spec create_workspace(User.t(), map()) ::
          {:ok, Workspace.t()} | {:error, :unconfirmed | Ecto.Changeset.t()}
  def create_workspace(%User{} = user, attrs) do
    Dwarpal.Tenancy.require_workspaces!()

    if Accounts.confirmed?(user) do
      attrs = attrs |> with_profile_defaults(user) |> stringify()

      case sys(fn -> insert_workspace(user, Workspace.create_changeset(%Workspace{}, attrs)) end) do
        {:ok, workspace} ->
          Callbacks.notify(:workspace_created, [workspace])
          {:ok, workspace}

        {:error, changeset} ->
          {:error, changeset}
      end
    else
      {:error, :unconfirmed}
    end
  end

  @doc "Changeset for the create-workspace form."
  def change_new_workspace(attrs \\ %{}) do
    Workspace.create_changeset(%Workspace{}, stringify(attrs), validate_unique: false)
  end

  defp insert_workspace(user, changeset) do
    Ecto.Multi.new()
    |> Ecto.Multi.insert(:workspace, changeset)
    |> Ecto.Multi.run(:slug_free, fn repo, %{workspace: workspace} ->
      # A slug that another workspace used to have still redirects there, so it
      # cannot be taken by a new workspace.
      if redirect_taken?(repo, workspace.slug, nil),
        do: {:error, Ecto.Changeset.add_error(changeset, :slug, "has already been taken")},
        else: {:ok, true}
    end)
    |> Ecto.Multi.insert(:membership, fn %{workspace: workspace} ->
      %Membership{workspace_id: workspace.id, user_id: user.id, roles: [@owner_role]}
    end)
    |> Ecto.Multi.run(:trial, fn repo, %{workspace: workspace} ->
      case Dwarpal.Plans.trial_row(workspace.id) do
        nil -> {:ok, nil}
        row -> repo.insert(row)
      end
    end)
    |> repo().transaction(transaction_mode())
    |> case do
      {:ok, %{workspace: workspace}} -> {:ok, workspace}
      {:error, :workspace, changeset, _} -> {:error, changeset}
      {:error, :slug_free, changeset, _} -> {:error, %{changeset | action: :insert}}
    end
  end

  # A savepoint needs a transaction to be inside. There is one when row-level
  # security is on (the system context opens it) and in tests; without either,
  # the insert is its own transaction.
  defp transaction_mode, do: if(repo().in_transaction?(), do: [mode: :savepoint], else: [])

  defp with_profile_defaults(attrs, user) do
    attrs = stringify(attrs)

    attrs
    |> Map.put_new("locale", user.locale)
    |> Map.put_new("time_zone", user.time_zone)
  end

  defp stringify(attrs), do: Map.new(attrs, fn {key, value} -> {to_string(key), value} end)

  ## Personal workspace (WS-07)

  @doc """
  Called when a user's email becomes verified. Creates their personal workspace
  when the app is set up for it (`tenancy: :personal`, or `:workspaces` with
  `workspace.personal_workspace` on); does nothing otherwise.
  """
  @spec after_user_verified(User.t()) :: :ok
  def after_user_verified(%User{} = user) do
    if Dwarpal.Tenancy.personal_workspace?(), do: ensure_personal_workspace(user)
    :ok
  end

  @doc """
  Creates the user's personal workspace if they do not have one. Safe to call
  more than once.
  """
  @spec ensure_personal_workspace(User.t()) ::
          {:ok, Workspace.t()} | {:error, :unconfirmed | Ecto.Changeset.t()}
  def ensure_personal_workspace(%User{} = user) do
    Dwarpal.Tenancy.require_workspaces!()

    if Accounts.confirmed?(user) do
      case sys(fn -> find_or_create_personal(user) end) do
        {:created, workspace} ->
          Callbacks.notify(:workspace_created, [workspace])
          {:ok, workspace}

        {:existing, workspace} ->
          {:ok, workspace}

        {:error, reason} ->
          {:error, reason}
      end
    else
      {:error, :unconfirmed}
    end
  end

  @doc """
  Gives every user a personal workspace, for an app that has turned workspaces
  on after it already had users (`tenancy: :personal`, or `:workspaces` with
  `workspace.personal_workspace`). It goes through the users in batches and can
  be run again: users who have one are left alone.

  Only users with a verified email get one, as when they verify it. The
  `workspace_created` callback runs for each workspace made.

  Options: `:dry_run` (count what would be made, make nothing) and `:batch_size`
  (default 200). Returns `%{created: n, existing: n, unconfirmed: n, failed: n}`;
  with `dry_run`, `created` is how many would be made. `mix dwarpal.tenancy.backfill`
  runs it.
  """
  @spec backfill_personal_workspaces(keyword()) :: %{
          created: non_neg_integer(),
          existing: non_neg_integer(),
          unconfirmed: non_neg_integer(),
          failed: non_neg_integer()
        }
  def backfill_personal_workspaces(opts \\ []) do
    Dwarpal.Tenancy.require_workspaces!()
    size = Keyword.get(opts, :batch_size, 200)
    totals = %{created: 0, existing: 0, unconfirmed: 0, failed: 0}
    backfill_batch(nil, size, Keyword.get(opts, :dry_run, false), totals)
  end

  defp backfill_batch(after_id, size, dry_run?, totals) do
    query = from(u in User, order_by: [asc: u.id], limit: ^size)
    query = if after_id, do: where(query, [u], u.id > ^after_id), else: query

    case repo().all(query) do
      [] ->
        totals

      users ->
        totals = Enum.reduce(users, totals, &backfill_user(&1, dry_run?, &2))
        backfill_batch(List.last(users).id, size, dry_run?, totals)
    end
  end

  defp backfill_user(user, dry_run?, totals) do
    cond do
      not Accounts.confirmed?(user) -> bump(totals, :unconfirmed)
      has_personal_workspace?(user) -> bump(totals, :existing)
      dry_run? -> bump(totals, :created)
      true -> backfill_create(user, totals)
    end
  end

  defp backfill_create(user, totals) do
    case ensure_personal_workspace(user) do
      {:ok, _workspace} -> bump(totals, :created)
      {:error, _reason} -> bump(totals, :failed)
    end
  end

  defp has_personal_workspace?(user),
    do:
      sys(fn ->
        repo().exists?(from w in Workspace, where: w.personal_user_id == ^user.id)
      end)

  defp bump(totals, key), do: Map.update!(totals, key, &(&1 + 1))

  defp find_or_create_personal(user) do
    case repo().get_by(Workspace, personal_user_id: user.id) do
      nil -> create_personal_workspace(user)
      workspace -> {:existing, workspace}
    end
  end

  defp create_personal_workspace(user) do
    name = personal_name(user)

    changeset =
      %Workspace{personal_user_id: user.id}
      |> Workspace.create_changeset(
        %{
          "name" => name,
          "slug" => available_slug(name),
          "locale" => user.locale,
          "time_zone" => user.time_zone
        },
        validate_unique: false
      )

    case insert_workspace(user, changeset) do
      {:ok, workspace} ->
        {:created, workspace}

      {:error, _changeset} ->
        # Two requests raced to create it; the other one won.
        case repo().get_by(Workspace, personal_user_id: user.id) do
          nil -> {:error, :could_not_create}
          workspace -> {:existing, workspace}
        end
    end
  end

  defp personal_name(%User{name: name}) when is_binary(name) and name != "", do: name
  defp personal_name(%User{email: email}), do: email |> String.split("@") |> hd()

  ## Slugs

  @doc """
  Suggests a slug from a name: lowercase, with runs of other characters turned
  into one hyphen. The result may be too short or reserved; `available_slug/1`
  makes sure it is usable.
  """
  @spec suggest_slug(String.t()) :: String.t()
  def suggest_slug(name) when is_binary(name) do
    name
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/, "-")
    |> String.trim("-")
    |> String.slice(0, 40)
    |> String.trim("-")
  end

  @doc """
  A valid slug that is not in use, based on `name`. A random suffix is added
  when the plain slug is short, reserved or taken.
  """
  @spec available_slug(String.t()) :: String.t()
  def available_slug(name) do
    base = suggest_slug(name)
    if usable_slug?(base), do: base, else: suffixed(base)
  end

  defp suffixed(base) do
    base = if base == "", do: "workspace", else: String.slice(base, 0, 34)
    candidate = base <> "-" <> Base.encode16(:crypto.strong_rand_bytes(2), case: :lower)
    if usable_slug?(candidate), do: candidate, else: suffixed(base)
  end

  defp usable_slug?(slug) do
    Workspace.valid_slug?(slug) and not slug_in_use?(slug)
  end

  @doc "True when a workspace uses `slug`, or one used it before and still redirects."
  def slug_in_use?(slug) when is_binary(slug) do
    sys(fn ->
      repo().exists?(from w in Workspace, where: w.slug == ^slug) or
        repo().exists?(from r in SlugRedirect, where: r.slug == ^slug)
    end)
  end

  defp redirect_taken?(repo, slug, workspace_id) do
    query = from r in SlugRedirect, where: r.slug == ^slug

    query =
      if workspace_id, do: from(r in query, where: r.workspace_id != ^workspace_id), else: query

    repo.exists?(query)
  end

  ## Finding

  @doc "Gets a workspace by id, or `nil`."
  def get_workspace(id), do: sys(fn -> repo().get(Workspace, id) end)

  @doc "Gets a workspace by its current slug, or `nil`."
  def get_workspace_by_slug(slug) when is_binary(slug),
    do: sys(fn -> repo().get_by(Workspace, slug: String.downcase(slug)) end)

  @doc "The membership of `user` in `workspace`, or `nil`."
  def get_membership(%User{id: user_id}, %Workspace{id: workspace_id}),
    do: sys(fn -> repo().get_by(Membership, user_id: user_id, workspace_id: workspace_id) end)

  @doc """
  The workspaces a user belongs to, as `{workspace, membership}` pairs. The
  last used one comes first, then the rest by name.
  """
  @spec list_workspaces(User.t()) :: [{Workspace.t(), Membership.t()}]
  def list_workspaces(%User{id: user_id, last_workspace_id: last_id}) do
    query =
      from w in Workspace,
        join: m in Membership,
        on: m.workspace_id == w.id and m.user_id == ^user_id,
        where: is_nil(w.deleted_at) and is_nil(m.login_disabled_at),
        select: {w, m}

    query =
      if last_id,
        do: from([w, m] in query, order_by: [desc: w.id == ^last_id, asc: w.name]),
        else: from([w, m] in query, order_by: [asc: w.name])

    sys(fn -> repo().all(query) end)
  end

  @doc """
  Finds the workspace for `slug` and builds the scope for `user`, in one query
  (WS-04).

  `all_roles: true` ignores role switching (see `Dwarpal.Scope.for_membership/5`).

  Returns:

    * `{:ok, scope}` - the user is a member.
    * `{:redirect, new_slug}` - the slug is an old one of a workspace the user
      belongs to.
    * `:error` - there is no such workspace, or the user is not a member. The
      two cannot be told apart, so a workspace's existence is not revealed.
  """
  @spec load_scope(User.t(), String.t(), keyword()) ::
          {:ok, Scope.t()} | {:redirect, String.t()} | :error
  def load_scope(%User{id: user_id, sso_limited_to: only} = user, slug, opts \\ [])
      when is_binary(slug) do
    slug = String.downcase(slug)

    query =
      from w in Workspace,
        join: m in Membership,
        on: m.workspace_id == w.id and m.user_id == ^user_id,
        where: w.slug == ^slug and is_nil(w.deleted_at) and is_nil(m.login_disabled_at),
        select: {w, m}

    # A single sign-on session opens its own workspace only.
    query = if only, do: where(query, [w], w.id == ^only), else: query

    started = System.monotonic_time()

    result =
      sys(fn ->
        case repo().one(query) do
          {workspace, membership} ->
            custom = Dwarpal.Roles.permission_table(workspace.id)
            scope = Scope.for_membership(user, workspace, membership, custom, opts)
            {:ok, %{scope | apps: Dwarpal.Apps.load_enabled(workspace.id)}}

          nil ->
            find_redirect(user_id, slug)
        end
      end)

    Dwarpal.Telemetry.execute(
      [:tenant, :resolved],
      %{duration: System.monotonic_time() - started},
      %{result: resolution(result), workspace_id: resolved_id(result)}
    )

    result
  end

  defp resolution({:ok, _scope}), do: :ok
  defp resolution({:redirect, _slug}), do: :redirect
  defp resolution(:error), do: :not_found

  defp resolved_id({:ok, scope}), do: scope.workspace.id
  defp resolved_id(_), do: nil

  defp find_redirect(user_id, slug) do
    query =
      from r in SlugRedirect,
        join: w in Workspace,
        on: w.id == r.workspace_id,
        join: m in Membership,
        on: m.workspace_id == w.id and m.user_id == ^user_id,
        where: r.slug == ^slug and is_nil(w.deleted_at) and is_nil(m.login_disabled_at),
        select: w.slug

    case repo().one(query) do
      nil -> :error
      current -> {:redirect, current}
    end
  end

  @doc false
  # True when `load_scope/2` refused only because of the single sign-on session.
  def sso_restricted?(%User{sso_limited_to: nil}, _slug), do: false

  def sso_restricted?(%User{} = user, slug),
    do: load_scope(%{user | sso_limited_to: nil}, slug) != :error

  ## Switching (WS-02, WS-03)

  @doc """
  Records the workspace as the user's last used one. Returns the user, updated.
  Does no query when it is already the last used one.
  """
  @spec touch_last_used(User.t(), Workspace.t()) :: User.t()
  def touch_last_used(%User{last_workspace_id: id} = user, %Workspace{id: id}), do: user

  def touch_last_used(%User{} = user, %Workspace{id: workspace_id}) do
    repo().update_all(from(u in User, where: u.id == ^user.id),
      set: [last_workspace_id: workspace_id]
    )

    %{user | last_workspace_id: workspace_id}
  end

  @doc """
  Where to send a signed-in user: their last used workspace (`link/2`), if they still
  belong to it. `nil` when there is none, so the app can show the picker.
  A single sign-on session is sent to its own workspace.
  """
  @spec landing_path(User.t()) :: String.t() | nil
  def landing_path(%User{sso_limited_to: only} = user) when not is_nil(only),
    do: landing_path(%{user | last_workspace_id: only, sso_limited_to: nil})

  def landing_path(%User{last_workspace_id: nil}), do: nil

  def landing_path(%User{id: user_id, last_workspace_id: workspace_id}) do
    query =
      from w in Workspace,
        join: m in Membership,
        on: m.workspace_id == w.id and m.user_id == ^user_id,
        where: w.id == ^workspace_id and is_nil(w.deleted_at) and is_nil(m.login_disabled_at),
        select: w.slug

    case sys(fn -> repo().one(query) end) do
      nil -> nil
      slug -> link(slug)
    end
  end

  @doc """
  The path to a workspace, as the resolver in use builds it
  (`Dwarpal.Workspaces.Resolver`). With the default, the configured path prefix:

      Dwarpal.Workspaces.path(workspace)           #=> "/w/acme"
      Dwarpal.Workspaces.path("acme", "/invoices") #=> "/w/acme/invoices"

  With personal workspaces there is no workspace in the URL:
  `path(workspace, "/invoices")` is `"/invoices"`.
  """
  @spec path(Workspace.t() | String.t(), String.t()) :: String.t()
  def path(workspace_or_slug, rest \\ "") do
    Dwarpal.Workspaces.Resolver.path(
      Dwarpal.Workspaces.Resolver.current(),
      workspace_or_slug,
      rest
    )
  end

  @doc """
  The full address of a workspace's page, for an email or anywhere else read
  away from the app:

      Dwarpal.Workspaces.url("acme", "/invoices") #=> "https://myapp.com/w/acme/invoices"

  The host is the resolver's `origin/1` when it has one, else the endpoint's
  `url/0`.
  """
  @spec url(Workspace.t() | String.t(), String.t()) :: String.t()
  def url(workspace_or_slug, rest \\ "") do
    origin =
      Dwarpal.Workspaces.Resolver.origin(
        Dwarpal.Workspaces.Resolver.current(),
        workspace_or_slug
      ) || String.trim_trailing(Dwarpal.Config.get(:endpoint).url(), "/")

    origin <> path(workspace_or_slug, rest)
  end

  @doc """
  Where to link to a workspace's page from a page that may be on another host,
  such as the list of workspaces. It is `path/2`, unless the resolver has an
  `origin/1`, when it is the full address.

  `<.link navigate={...}>` takes either. `push_navigate/2` and `redirect/2` with
  `:to` take only a path: give a full address as `:external`.
  """
  @spec link(Workspace.t() | String.t(), String.t()) :: String.t()
  def link(workspace_or_slug, rest \\ "") do
    resolver = Dwarpal.Workspaces.Resolver.current()
    origin = Dwarpal.Workspaces.Resolver.origin(resolver, workspace_or_slug)
    (origin || "") <> path(workspace_or_slug, rest)
  end

  @doc """
  The slug of the one workspace this deployment serves in dedicated-instance
  mode (WS-15), or `nil` in shared, many-workspace mode. Set with
  `config :dwarpal, workspace: [dedicated: "acme"]`.
  """
  @spec dedicated() :: String.t() | nil
  def dedicated do
    case Dwarpal.Config.get([:workspace, :dedicated]) do
      slug when is_binary(slug) and slug != "" -> slug
      _ -> nil
    end
  end

  @doc """
  True when the app runs as a dedicated instance (WS-15). Use it to hide the
  workspace switcher and "create workspace" in your UI.
  """
  @spec dedicated?() :: boolean()
  def dedicated?, do: dedicated() != nil

  ## Settings (WS-08)

  @doc "Changeset for the workspace settings form."
  def change_workspace(%Workspace{} = workspace, attrs \\ %{}) do
    Workspace.settings_changeset(workspace, stringify(attrs), validate_unique: false)
  end

  @doc """
  Changes the settings of the scope's workspace. Needs the `settings:edit`
  permission.

  When the slug changes, the old slug keeps working and redirects to the new
  one. A slug that another workspace used before cannot be taken.
  """
  @spec update_workspace(Scope.t(), map()) ::
          {:ok, Workspace.t()} | {:error, :forbidden | Ecto.Changeset.t()}
  def update_workspace(%Scope{workspace: %Workspace{} = workspace} = scope, attrs) do
    if Scope.permitted?(scope, "settings:edit") do
      changeset = Workspace.settings_changeset(workspace, stringify(attrs))

      with {:ok, updated} = ok <- sys(fn -> update_settings(workspace, changeset) end) do
        Dwarpal.Audit.log("workspace.updated",
          workspace: updated,
          actor: scope.user,
          metadata: %{changed: changeset.changes |> Map.keys() |> Enum.map(&to_string/1)}
        )

        ok
      end
    else
      {:error, :forbidden}
    end
  end

  def update_workspace(%Scope{}, _attrs), do: {:error, :forbidden}

  @doc """
  Merges `changes` into the workspace's `metadata` map (see `Dwarpal.Metadata`):
  your app's own small fields. A `nil` value removes a key. Needs the
  `settings:edit` permission.
  """
  @spec put_workspace_metadata(Scope.t(), map()) ::
          {:ok, Workspace.t()} | {:error, :forbidden | Ecto.Changeset.t()}
  def put_workspace_metadata(%Scope{workspace: %Workspace{} = workspace} = scope, changes)
      when is_map(changes) do
    if Scope.permitted?(scope, "settings:edit") do
      with {:ok, updated} = ok <-
             sys(fn -> Dwarpal.Metadata.update(repo(), workspace, changes) end) do
        Dwarpal.Audit.log("workspace.updated",
          workspace: updated,
          actor: scope.user,
          metadata: %{changed: ["metadata"]}
        )

        ok
      end
    else
      {:error, :forbidden}
    end
  end

  def put_workspace_metadata(%Scope{}, _changes), do: {:error, :forbidden}

  ## Lifecycle (WS-10, CF-08)

  @doc """
  Soft-deletes the scope's workspace. The owner only: it needs the
  `workspace:delete` permission, which the `owner` role holds by default. A
  personal workspace cannot be deleted. The workspace is hidden at once (it
  stops resolving) and purged after `workspace.deleted_retention_days`;
  `restore_workspace/2` brings it back until then.
  """
  @spec soft_delete_workspace(Scope.t()) ::
          {:ok, Workspace.t()} | {:error, :forbidden | :personal_workspace | :already_deleted}
  def soft_delete_workspace(%Scope{workspace: %Workspace{} = workspace} = scope) do
    cond do
      not Scope.permitted?(scope, "workspace:delete") ->
        {:error, :forbidden}

      workspace.personal_user_id != nil ->
        {:error, :personal_workspace}

      not is_nil(workspace.deleted_at) ->
        {:error, :already_deleted}

      true ->
        updated =
          sys(fn -> workspace |> Ecto.Changeset.change(deleted_at: now()) |> repo().update!() end)

        Dwarpal.Audit.log("workspace.deleted", workspace: updated, actor: scope.user)
        {:ok, updated}
    end
  end

  def soft_delete_workspace(%Scope{}), do: {:error, :forbidden}

  @doc """
  The user's soft-deleted workspaces that they own and that are still within
  the retention window, newest deletion first. These are what `restore_workspace/2`
  can bring back.
  """
  @spec list_deleted_workspaces(User.t()) :: [Workspace.t()]
  def list_deleted_workspaces(%User{id: user_id}) do
    cutoff = retention_cutoff()

    sys(fn ->
      repo().all(
        from w in Workspace,
          join: m in Membership,
          on: m.workspace_id == w.id and m.user_id == ^user_id,
          where:
            not is_nil(w.deleted_at) and w.deleted_at > ^cutoff and
              fragment("? = ANY(?)", ^@owner_role, m.roles),
          order_by: [desc: w.deleted_at]
      )
    end)
  end

  @doc """
  Restores a soft-deleted workspace the user owns, if it is still within the
  retention window. Returns `{:error, :expired}` once the window has passed (the
  workspace is then only waiting to be purged).
  """
  @spec restore_workspace(User.t(), Ecto.UUID.t()) ::
          {:ok, Workspace.t()} | {:error, :not_found | :forbidden | :expired}
  def restore_workspace(%User{} = user, workspace_id) do
    with {:ok, id} <- cast_uuid(workspace_id),
         %Workspace{deleted_at: deleted_at} = workspace when not is_nil(deleted_at) <-
           sys(fn -> repo().get(Workspace, id) end),
         :ok <- ensure_owner(user, workspace),
         :ok <- ensure_within_retention(workspace) do
      updated =
        sys(fn -> workspace |> Ecto.Changeset.change(deleted_at: nil) |> repo().update!() end)

      Dwarpal.Audit.log("workspace.restored", workspace: updated, actor: user)
      {:ok, updated}
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Suspends a workspace. A platform operation: it needs the
  `platform_workspaces:suspend` platform permission (the `platform_admin` role
  holds it). A suspended workspace still exists, but access is refused with
  `Dwarpal.Workspaces.SuspendedError` until `unsuspend_workspace/2`.
  """
  @spec suspend_workspace(Scope.t(), Ecto.UUID.t()) ::
          {:ok, Workspace.t()} | {:error, :forbidden | :not_found}
  def suspend_workspace(%Scope{} = scope, workspace_id),
    do: set_status(scope, workspace_id, "suspended", "workspace.suspended")

  @doc "Lifts a suspension (WS-10). Needs `platform_workspaces:suspend`."
  @spec unsuspend_workspace(Scope.t(), Ecto.UUID.t()) ::
          {:ok, Workspace.t()} | {:error, :forbidden | :not_found}
  def unsuspend_workspace(%Scope{} = scope, workspace_id),
    do: set_status(scope, workspace_id, "active", "workspace.unsuspended")

  @doc """
  A JSON-encodable map of the workspace's data (WS-16): its profile, members,
  custom roles, setting overrides, domains, enabled apps, pending invitations
  and plan, plus the host app's own data under `"app"`
  (`c:Dwarpal.Callbacks.export_workspace_data/1`).

  Only an owner may export, and only while `workspace.export_enabled` is on.
  Returns `{:ok, map}`, `{:error, :forbidden}` (not the owner) or
  `{:error, :disabled}` (the feature is off). The audit log is not included.
  """
  @spec export_workspace(Scope.t()) :: {:ok, map()} | {:error, :forbidden | :disabled}
  def export_workspace(%Scope{user: %User{} = user, workspace: %Workspace{} = workspace} = scope) do
    with :ok <- ensure_export_enabled(),
         :ok <- ensure_acting_owner(scope),
         :ok <- ensure_owner(user, workspace) do
      {:ok, build_export(scope, workspace)}
    end
  end

  def export_workspace(%Scope{}), do: {:error, :forbidden}

  @doc """
  Hard-deletes soft-deleted workspaces whose retention window has passed. Calls
  `c:Dwarpal.Callbacks.delete_workspace_data/1` first, then removes the
  workspace (its memberships, invitations and other workspace rows cascade). The
  host schedules this; there is no built-in scheduler. Each workspace is purged
  in its own transaction, so one host failure does not stop the rest. Returns
  `{purged, failed}`.
  """
  @spec purge_due_workspaces() :: {non_neg_integer(), non_neg_integer()}
  def purge_due_workspaces do
    cutoff = retention_cutoff()

    due =
      sys(fn ->
        repo().all(
          from w in Workspace, where: not is_nil(w.deleted_at) and w.deleted_at <= ^cutoff
        )
      end)

    Enum.reduce(due, {0, 0}, fn workspace, {purged, failed} ->
      case purge_workspace(workspace) do
        :ok -> {purged + 1, failed}
        {:error, _} -> {purged, failed + 1}
      end
    end)
  end

  defp set_status(%Scope{} = scope, workspace_id, status, action) do
    with :ok <- ensure_platform(scope, "platform_workspaces:suspend"),
         {:ok, id} <- cast_uuid(workspace_id),
         %Workspace{deleted_at: nil} = workspace <- sys(fn -> repo().get(Workspace, id) end) do
      updated =
        sys(fn -> workspace |> Ecto.Changeset.change(status: status) |> repo().update!() end)

      Dwarpal.Audit.log(action, workspace: updated, actor: scope.user)
      {:ok, updated}
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :not_found}
    end
  end

  defp purge_workspace(workspace) do
    result =
      Tenant.system(fn ->
        repo().transaction(fn ->
          case Callbacks.delete_workspace_data(workspace) do
            :ok -> repo().delete!(workspace)
            {:error, reason} -> repo().rollback(reason)
          end
        end)
      end)

    case result do
      {:ok, _deleted} ->
        # The workspace row is gone now, so record its id in metadata rather
        # than as the (foreign-keyed) workspace.
        Dwarpal.Audit.log("workspace.purged", metadata: %{workspace_id: workspace.id})
        :ok

      {:error, reason} ->
        Logger.error("Dwarpal: could not purge workspace #{workspace.id}: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp ensure_export_enabled do
    if Dwarpal.Settings.enabled?("workspace.export_enabled"),
      do: :ok,
      else: {:error, :disabled}
  end

  defp build_export(scope, workspace) do
    %{
      "workspace" => %{
        "id" => workspace.id,
        "name" => workspace.name,
        "slug" => workspace.slug,
        "status" => workspace.status,
        "locale" => workspace.locale,
        "time_zone" => workspace.time_zone,
        "metadata" => workspace.metadata,
        "created_at" => workspace.inserted_at,
        "deleted_at" => workspace.deleted_at
      },
      "members" =>
        for member <- Dwarpal.Members.list(scope) do
          %{
            "user_id" => member.user_id,
            "email" => member.user.email,
            "name" => member.user.name,
            "roles" => member.roles,
            "joined_at" => member.inserted_at
          }
        end,
      "roles" =>
        for role <- Dwarpal.Roles.list(scope) do
          %{"name" => role.name, "permissions" => role.permissions}
        end,
      "settings" =>
        for setting <- Dwarpal.Settings.describe(scope), setting.overridden? do
          %{"key" => setting.key, "value" => setting.value}
        end,
      "domains" =>
        for domain <- unwrap(Dwarpal.Workspaces.Domains.list(scope)) do
          %{
            "domain" => domain.domain,
            "verified" => not is_nil(domain.verified_at),
            "auto_join" => domain.auto_join,
            "join_role" => domain.join_role,
            "include_subdomains" => domain.include_subdomains
          }
        end,
      "apps" =>
        for app <- Dwarpal.Apps.list(scope), app.enabled? do
          %{"id" => app.id, "name" => app.name}
        end,
      "invitations" =>
        for invitation <- unwrap(Dwarpal.Invitations.list(scope)),
            pending_invitation?(invitation) do
          %{
            "email" => invitation.email,
            "roles" => invitation.roles,
            "sent_at" => invitation.inserted_at,
            "expires_at" => invitation.expires_at
          }
        end,
      "plan" => plan_export(scope),
      "app" => Callbacks.export_workspace_data(workspace)
    }
  end

  defp unwrap({:ok, list}), do: list
  defp unwrap(_), do: []

  defp pending_invitation?(invitation) do
    is_nil(invitation.accepted_at) and is_nil(invitation.revoked_at) and
      DateTime.compare(invitation.expires_at, DateTime.utc_now()) == :gt
  end

  defp plan_export(scope) do
    limits = Dwarpal.Plans.get(scope)
    {used, limit} = Dwarpal.Plans.seat_usage(scope)

    %{
      "name" => limits.name,
      "seats" => limits.seats,
      "seats_used" => used,
      "seats_limit" => limit,
      "quotas" => limits.quotas
    }
  end

  defp ensure_platform(scope, permission),
    do: if(Scope.platform_permitted?(scope, permission), do: :ok, else: {:error, :forbidden})

  # An owner working in another role is not an owner for the moment.
  defp ensure_acting_owner(%Scope{acting_role: role}) when role not in [nil, @owner_role],
    do: {:error, :forbidden}

  defp ensure_acting_owner(_scope), do: :ok

  defp ensure_owner(%User{id: user_id}, %Workspace{id: workspace_id}) do
    owner? =
      sys(fn ->
        repo().exists?(
          from m in Membership,
            where:
              m.workspace_id == ^workspace_id and m.user_id == ^user_id and
                fragment("? = ANY(?)", ^@owner_role, m.roles)
        )
      end)

    if owner?, do: :ok, else: {:error, :forbidden}
  end

  defp ensure_within_retention(%Workspace{deleted_at: at}) do
    if DateTime.compare(at, retention_cutoff()) == :gt, do: :ok, else: {:error, :expired}
  end

  defp retention_cutoff do
    days = Dwarpal.Settings.get("workspace.deleted_retention_days")
    DateTime.add(DateTime.utc_now(:second), -days * 86_400, :second)
  end

  defp cast_uuid(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> {:ok, id}
      :error -> {:error, :not_found}
    end
  end

  defp now, do: DateTime.utc_now(:second)

  defp update_settings(workspace, changeset) do
    old_slug = workspace.slug
    new_slug = Ecto.Changeset.get_field(changeset, :slug)

    Ecto.Multi.new()
    |> Ecto.Multi.update(:workspace, changeset)
    |> Ecto.Multi.run(:redirects, fn repo, %{workspace: updated} ->
      cond do
        new_slug == old_slug ->
          {:ok, :unchanged}

        redirect_taken?(repo, new_slug, workspace.id) ->
          {:error, Ecto.Changeset.add_error(changeset, :slug, "has already been taken")}

        true ->
          # Reclaiming one of its own old slugs frees that redirect.
          repo.delete_all(
            from r in SlugRedirect, where: r.workspace_id == ^workspace.id and r.slug == ^new_slug
          )

          repo.insert!(%SlugRedirect{workspace_id: updated.id, slug: old_slug})
          {:ok, :redirect_added}
      end
    end)
    |> repo().transaction(transaction_mode())
    |> case do
      {:ok, %{workspace: updated}} -> {:ok, updated}
      {:error, :workspace, changeset, _} -> {:error, changeset}
      {:error, :redirects, changeset, _} -> {:error, %{changeset | action: :update}}
    end
  end
end
