defmodule Dwarpal.Apps do
  @moduledoc """
  The registry of apps that run on the platform, and which of them each
  workspace has switched on (AP-01, AP-02).

  An app is declared in config with the permissions it owns:

      config :dwarpal,
        apps: [
          gst: [name: "GST", permissions: ["invoice:create", "invoice:read"], default: true],
          quotes: [name: "Quotes", permissions: ["quote:create"], default: false]
        ]

  Roles grant those permissions as usual (`:roles`). An app's permissions only
  count in a workspace where the app is on, so switching an app off also takes
  away what its permissions allowed, even in code that never checks the app.
  `Dwarpal.can?/2` does this for you. Data is kept: switching the app back on
  restores everything.

  A workspace with no saved choice uses the app's `default`. Anyone holding the
  `apps:manage` permission (owner and admin by default) switches apps with
  `enable/2` and `disable/2`.

  ## Guarding routes

  Name the app in the router, after the workspace is loaded:

      scope "/w/:slug", MyAppWeb do
        pipe_through [:browser, :require_authenticated_user, :fetch_current_workspace]

        # Controllers: plug :require_app, :gst

        live_session :gst,
          on_mount: [
            {Dwarpal.Auth.LiveHooks, :require_authenticated},
            {Dwarpal.Auth.LiveHooks, :require_workspace},
            {Dwarpal.Auth.LiveHooks, {:require_app, :gst}}
          ] do
          live "/gst", GstLive
        end
      end

  A switched-off app raises `Dwarpal.Apps.NotEnabledError` (a 403 page naming
  the app). Hide links with `Dwarpal.Components.app_enabled/1`.
  """

  import Ecto.Query, warn: false

  alias Dwarpal.Apps.{NotEnabledError, WorkspaceApp}
  alias Dwarpal.Plans
  alias Dwarpal.{Events, Members, Query, Scope, Tenant}

  @type app :: %{
          id: String.t(),
          name: String.t(),
          permissions: [String.t()],
          default: boolean()
        }

  defp repo, do: Dwarpal.Config.get(:repo)

  ## The registry (config only, no database)

  @doc "Every app declared in config."
  @spec registry() :: [app()]
  def registry do
    for {id, opts} <- Dwarpal.Config.get(:apps) do
      %{
        id: Atom.to_string(id),
        name: opts[:name],
        permissions: opts[:permissions],
        default: opts[:default]
      }
    end
  end

  @doc "One app by id (a string or an atom), or `nil`."
  @spec get(atom() | String.t()) :: app() | nil
  def get(id) when is_atom(id) and not is_nil(id), do: get(Atom.to_string(id))
  def get(id) when is_binary(id), do: Enum.find(registry(), &(&1.id == id))
  def get(_), do: nil

  @doc "The ids of apps that are on in a workspace with no saved choice."
  @spec default_ids() :: MapSet.t(String.t())
  def default_ids, do: for(%{default: true, id: id} <- registry(), into: MapSet.new(), do: id)

  @doc "The id of the app that owns a permission, or `nil` for any other permission."
  @spec owner(String.t()) :: String.t() | nil
  def owner(permission) when is_binary(permission) do
    Enum.find_value(registry(), fn %{id: id, permissions: permissions} ->
      if permission in permissions, do: id
    end)
  end

  ## Reading a workspace's apps

  @doc """
  True when the app is on in the scope's workspace, as of when the scope was
  loaded. False for an unknown app and for a scope outside a workspace.
  """
  @spec enabled?(Scope.t() | nil, atom() | String.t()) :: boolean()
  def enabled?(%Scope{} = scope, id) do
    case get(id) do
      nil -> false
      %{id: id} -> Scope.in_workspace?(scope) and Scope.app_enabled?(scope, id)
    end
  end

  def enabled?(_scope, _id), do: false

  @doc """
  Returns `:ok` when the app is on, and raises `Dwarpal.Apps.NotEnabledError`
  (a 403) when it is not. Raises `ArgumentError` for an app that is not in
  config, which is a mistake in the router, not a user error.
  """
  @spec require!(Scope.t() | nil, atom() | String.t()) :: :ok
  def require!(scope, id) do
    case get(id) do
      nil ->
        raise ArgumentError, "unknown app #{inspect(id)}; declare it under config :dwarpal, :apps"

      app ->
        if enabled?(scope, id), do: :ok, else: raise(NotEnabledError, app: app.id, name: app.name)
    end
  end

  @doc """
  Every app with whether the workspace has it on, read from the database now
  (unlike `enabled?/2`, which uses the scope as loaded). Any member may read it.
  """
  @spec list(Scope.t()) :: [map()]
  def list(%Scope{} = scope) do
    {:ok, enabled} = Tenant.transaction(scope, fn -> load_enabled(Query.workspace_id!(scope)) end)
    Enum.map(registry(), &Map.put(&1, :enabled?, MapSet.member?(enabled, &1.id)))
  end

  @doc """
  The ids of apps that are on in a workspace: saved choices over the defaults.
  Call it inside a transaction for that workspace or `Dwarpal.Tenant.system/1`.
  With no apps in config there is nothing to look up, so it does not query.
  """
  @spec load_enabled(Ecto.UUID.t()) :: MapSet.t(String.t())
  def load_enabled(workspace_id) do
    if registry() == [], do: MapSet.new(), else: load_choices(workspace_id)
  end

  defp load_choices(workspace_id) do
    choices =
      from(a in WorkspaceApp, where: a.workspace_id == ^workspace_id, select: {a.app, a.enabled})
      |> repo().all()

    known = MapSet.new(registry(), & &1.id)

    Enum.reduce(choices, default_ids(), fn
      {app, true}, acc -> if app in known, do: MapSet.put(acc, app), else: acc
      {app, false}, acc -> MapSet.delete(acc, app)
    end)
  end

  ## Switching

  @doc """
  Switches an app on for the scope's workspace. Needs `apps:manage`, checked
  against the user's roles as saved now. Open pages follow at once.

  Returns `{:ok, app}` (with `:enabled?`), `{:error, :unknown_app}`,
  `{:error, :forbidden}`, or `{:error, :app_not_in_plan}` when the workspace's
  plan does not allow this app (AP-03). Apps already on when a plan is
  downgraded keep running; only switching on a disallowed app is refused.
  """
  @spec enable(Scope.t(), atom() | String.t()) ::
          {:ok, map()} | {:error, :unknown_app | :forbidden | :app_not_in_plan}
  def enable(scope, id), do: set(scope, id, true)

  @doc "Switches an app off. Its data is kept. See `enable/2`."
  @spec disable(Scope.t(), atom() | String.t()) ::
          {:ok, map()} | {:error, :unknown_app | :forbidden}
  def disable(scope, id), do: set(scope, id, false)

  defp set(%Scope{} = scope, id, enabled?) do
    workspace_id = Query.workspace_id!(scope)

    with %{} = app <- get(id) || {:error, :unknown_app},
         :ok <- Members.check_permission(scope, "apps:manage") do
      result =
        Tenant.transaction(scope, fn ->
          # The plan's app allowlist is checked in the same transaction as the
          # write. Only switching an app on is gated; disabling is always allowed.
          if enabled? and not Plans.app_allowed?(workspace_id, app.id) do
            repo().rollback(:app_not_in_plan)
          else
            repo().insert!(
              %WorkspaceApp{
                workspace_id: workspace_id,
                app: app.id,
                enabled: enabled?,
                updated_by_id: scope.user && scope.user.id
              },
              on_conflict: {:replace, [:enabled, :updated_by_id, :updated_at]},
              conflict_target: [:workspace_id, :app]
            )
          end
        end)

      case result do
        {:ok, _} ->
          Events.apps_changed(workspace_id, app.id, enabled?)

          Dwarpal.Audit.log(if(enabled?, do: "app.enabled", else: "app.disabled"),
            workspace: workspace_id,
            actor: scope.user,
            metadata: %{app: app.id}
          )

          {:ok, Map.put(app, :enabled?, enabled?)}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end
end
