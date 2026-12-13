defmodule Dwarpal.Workspaces.Plugs do
  @moduledoc """
  Plugs that find the workspace for a request from the URL slug (WS-04).

  Put `fetch_current_workspace` after `require_authenticated_user`, inside a
  router scope that has the slug in its path:

      import Dwarpal.Auth
      import Dwarpal.Workspaces.Plugs

      scope "/w/:slug", MyAppWeb do
        pipe_through [:browser, :require_authenticated_user, :fetch_current_workspace]
        live "/", DashboardLive
      end

  It replaces `conn.assigns.current_scope` with a scope that has the workspace,
  the membership and the permissions, and records the workspace as the user's
  last used one (WS-03).

  A workspace that does not exist, or that the user does not belong to, gives a
  404 (`Dwarpal.Workspaces.NotFoundError`). An old slug redirects to the
  workspace's current one (WS-08).
  """

  import Plug.Conn

  alias Dwarpal.{Auth, Scope, Workspaces}
  alias Dwarpal.Workspaces.{NotFoundError, Resolver, SuspendedError, Workspace}

  @doc """
  Requires a workspace permission, or raises `Dwarpal.ForbiddenError` (a 403).
  Use it after `fetch_current_workspace`:

      pipe_through [:browser, :require_authenticated_user, :fetch_current_workspace]

      scope "/settings" do
        plug :require_permission, "settings:edit"
      end

  A visitor who is not signed in is sent to the sign-in page instead.
  """
  def require_permission(conn, permission) when is_binary(permission) do
    guard(conn, permission, &Dwarpal.authorize!/2)
  end

  @doc """
  Requires the app to be switched on in the workspace (AP-02), or raises
  `Dwarpal.Apps.NotEnabledError` (a 403 page that names the app). Use it after
  `fetch_current_workspace`:

      scope "/invoices" do
        plug :require_app, :gst
      end
  """
  def require_app(conn, app) when is_atom(app) or is_binary(app) do
    scope = conn.assigns[:current_scope] || Scope.new()

    if Scope.signed_in?(scope) do
      Dwarpal.Apps.require!(scope, app)
      conn
    else
      Auth.require_authenticated_user(conn, [])
    end
  end

  @doc "Like `require_permission/2`, for a platform permission (RP-06)."
  def require_platform_permission(conn, permission) when is_binary(permission) do
    guard(conn, permission, &Dwarpal.platform_authorize!/2)
  end

  defp guard(conn, permission, check) do
    scope = conn.assigns[:current_scope] || Scope.new()

    if Scope.signed_in?(scope) do
      check.(scope, permission)
      conn
    else
      Auth.require_authenticated_user(conn, [])
    end
  end

  @doc """
  Assigns the workspace scope. The workspace is found by the resolver in use,
  which by default reads the `:slug` path parameter (see
  `Dwarpal.Workspaces.Resolver`). Pass `resolver: Module` to use another for
  this pipeline.
  """
  def fetch_current_workspace(conn, opts) do
    scope = conn.assigns[:current_scope] || Scope.new()

    if Scope.signed_in?(scope) do
      request = %{params: conn.path_params, host: conn.host, path: conn.request_path}

      case Resolver.resolve(Resolver.current(opts), request, scope.user) do
        {:ok, slug} -> load(conn, scope.user, slug)
        :none -> raise NotFoundError
      end
    else
      Auth.require_authenticated_user(conn, opts)
    end
  end

  defp load(conn, user, slug) do
    case Workspaces.load_scope(user, slug) do
      {:ok, %Scope{} = scope} ->
        if Workspace.suspended?(scope.workspace), do: raise(SuspendedError)
        user = Workspaces.touch_last_used(user, scope.workspace)
        assign(conn, :current_scope, %{scope | user: user})

      {:redirect, new_slug} ->
        redirect_to_current_slug(conn, slug, new_slug)

      :error ->
        raise NotFoundError
    end
  end

  defp redirect_to_current_slug(conn, old_slug, new_slug) do
    prefix = Dwarpal.Config.get([:workspace, :path_prefix])
    from = prefix <> "/" <> old_slug
    to = prefix <> "/" <> new_slug

    path = String.replace_prefix(conn.request_path, from, to)
    location = if conn.query_string == "", do: path, else: path <> "?" <> conn.query_string

    # 301 for reads; 308 keeps the method and body of anything else.
    status = if conn.method in ["GET", "HEAD"], do: 301, else: 308

    conn
    |> put_resp_header("location", location)
    |> send_resp(status, "")
    |> halt()
  end
end
