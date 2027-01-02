defmodule @@WEB_MODULE@@.DwarpalRouter do
  @moduledoc """
  The routes of the screens Dwarpal ships.

  In your router, after the `:browser` pipeline:

      import @@WEB_MODULE@@.DwarpalRouter
      dwarpal_routes()

  The router needs `import Dwarpal.Auth` and `import Dwarpal.Workspaces.Plugs`,
  and the `:browser` pipeline needs `plug :fetch_current_scope_for_user` and
  `plug Dwarpal.Locale`. `mix dwarpal.install` adds them.

  ## Your own screen in place of one

  Name it by the screen's module, such as `:workspace_members` for
  `@@WEB_MODULE@@.WorkspaceLive.Members` or `:user_login` for
  `@@WEB_MODULE@@.UserLive.Login`:

      dwarpal_routes(screens: [workspace_members: @@WEB_MODULE@@.MembersLive])

  A name that matches no screen is an error.
  """

  @doc """
  Defines sign-in, account, workspace, member and invitation routes.

  With `:none` or `:personal` (see `Dwarpal.Tenancy`) the workspace, member and
  invitation routes are left out. `screens:` replaces screens with your own.

  ## A workspace on its own subdomain

  `workspace_path: "/"` mounts the workspace routes at the root instead of under
  `/w/:slug`, for `Dwarpal.Workspaces.Resolver.Subdomain`:

      # config/config.exs
      config :dwarpal,
        workspace: [
          resolver: Dwarpal.Workspaces.Resolver.Subdomain,
          dashboard_path: "/dashboard"
        ]

      # router.ex
      dwarpal_routes(workspace_path: "/")

  The resolver and the routes must agree, and a mismatch stops the compile. Set
  the resolver and `dashboard_path` in `config/config.exs`, as both are read
  when the router is compiled.
  """
  defmacro dwarpal_routes(tenancy \\ :workspaces, opts \\ []) do
    {tenancy, opts} = if is_list(tenancy), do: {:workspaces, tenancy}, else: {tenancy, opts}

    overrides =
      for {name, module} <- Keyword.get(opts, :screens, []),
          do: {name, Macro.expand(module, __CALLER__)}

    case Keyword.keys(overrides) -- Enum.map(screens(), &screen_name/1) do
      [] -> :ok
      unknown -> raise ArgumentError, "dwarpal_routes has no screens #{inspect(unknown)}"
    end

    screen = fn module ->
      Keyword.get(overrides, screen_name(module), Module.concat(@@WEB_MODULE@@, module))
    end

    workspaces? = Dwarpal.Tenancy.workspace_screens?(tenancy)

    workspace_path = Keyword.get(opts, :workspace_path, "/w/:slug")
    config = Application.get_env(:dwarpal, :workspace, [])
    dashboard_path = Keyword.get(config, :dashboard_path, "/")
    if workspaces?, do: check_workspace_path!(config[:resolver], workspace_path)

    # `config :dwarpal, admin: [path: "/ops"]` moves the admin screens, and
    # `path: false` leaves them out.
    admin_path = :dwarpal |> Application.get_env(:admin, []) |> Keyword.get(:path, "/admin")

    workspace_list =
      if workspaces? do
        quote do
          live("/workspaces", unquote(screen.(WorkspaceLive.Index)), :index)
          live("/workspaces/new", unquote(screen.(WorkspaceLive.New)), :new)
        end
      end

    # The platform admin console's workspace screen only exists where there are
    # workspaces to administer (AD-02).
    admin_workspace_list =
      if workspaces? do
        quote do
          live("/workspaces", unquote(screen.(AdminLive.Workspaces)), :index)
          live("/workspaces/new", unquote(screen.(AdminLive.WorkspaceNew)), :new)
          live("/workspaces/:id", unquote(screen.(AdminLive.WorkspaceShow)), :show)
        end
      end

    admin_scope =
      if admin_path do
        quote do
          ## Platform admin console (AD-02). Each screen guards itself with a
          ## platform permission (see the LiveView's own on_mount).

          scope unquote(admin_path) do
            pipe_through([:browser, :require_authenticated_user])

            live_session :admin,
              on_mount: [
                {Dwarpal.Auth.LiveHooks, :require_authenticated},
                {Dwarpal.Auth.LiveHooks, :set_locale}
              ] do
              live("/", unquote(screen.(AdminLive.Overview)), :index)
              live("/users", unquote(screen.(AdminLive.Users)), :index)
              live("/features", unquote(screen.(AdminLive.Features)), :index)
              live("/roles", unquote(screen.(AdminLive.Roles)), :index)
              live("/general", unquote(screen.(AdminLive.General)), :index)
              live("/social", unquote(screen.(AdminLive.Social)), :index)
              live("/security", unquote(screen.(AdminLive.Security)), :index)
              live("/email", unquote(screen.(AdminLive.Email)), :index)
              live("/audit", unquote(screen.(AdminLive.Audit)), :index)
              unquote(admin_workspace_list)
            end

            # File downloads of the lists above.
            get("/export/:list", unquote(screen.(ExportController)), :show)
          end
        end
      end

    workspace_scope =
      if workspaces? do
        quote do
          ## Inside a workspace

          # So a change to either recompiles the router.
          _ = Application.compile_env(:dwarpal, [:workspace, :resolver])
          _ = Application.compile_env(:dwarpal, [:workspace, :dashboard_path])

          scope unquote(workspace_path) do
            pipe_through([:browser, :require_authenticated_user, :fetch_current_workspace])

            live_session :workspace,
              on_mount: [
                {Dwarpal.Auth.LiveHooks, :require_authenticated},
                {Dwarpal.Auth.LiveHooks, :require_workspace},
                {Dwarpal.Auth.LiveHooks, :set_locale}
              ] do
              live(unquote(dashboard_path), unquote(screen.(WorkspaceLive.Dashboard)), :show)
              live("/notifications", unquote(screen.(UserLive.Notifications)), :workspace)
              live("/settings", unquote(screen.(WorkspaceLive.Settings)), :general)
              live("/settings/overrides", unquote(screen.(WorkspaceLive.Settings)), :overrides)
              live("/settings/data", unquote(screen.(WorkspaceLive.Settings)), :data)
              live("/settings/danger", unquote(screen.(WorkspaceLive.Settings)), :danger)
              live("/members", unquote(screen.(WorkspaceLive.Members)), :index)
              live("/roles", unquote(screen.(WorkspaceLive.Roles)), :index)
              live("/roles/new", unquote(screen.(WorkspaceLive.RoleForm)), :new)
              live("/roles/:id/edit", unquote(screen.(WorkspaceLive.RoleForm)), :edit)
              live("/departments", unquote(screen.(WorkspaceLive.Departments)), :index)

              live(
                "/departments/reporting",
                unquote(screen.(WorkspaceLive.Departments)),
                :reporting
              )

              live("/departments/new", unquote(screen.(WorkspaceLive.DepartmentForm)), :new)
              live("/departments/:id/edit", unquote(screen.(WorkspaceLive.DepartmentForm)), :edit)
              live("/departments/:id", unquote(screen.(WorkspaceLive.DepartmentShow)), :members)

              live(
                "/departments/:id/roles",
                unquote(screen.(WorkspaceLive.DepartmentShow)),
                :roles
              )

              live("/invitations", unquote(screen.(WorkspaceLive.Invitations)), :index)
              live("/domains", unquote(screen.(WorkspaceLive.Domains)), :index)
              live("/custom-domains", unquote(screen.(WorkspaceLive.CustomDomains)), :index)
              live("/apps", unquote(screen.(WorkspaceLive.Apps)), :index)
              live("/audit", unquote(screen.(WorkspaceLive.Audit)), :index)
              live("/sso", unquote(screen.(WorkspaceLive.Sso)), :index)
              live("/webhooks", unquote(screen.(WorkspaceLive.Webhooks)), :index)
              live("/api-keys", unquote(screen.(WorkspaceLive.ApiKeys)), :index)
            end

            # File downloads, so plain controller routes rather than LiveViews.
            post("/role", @@WEB_MODULE@@.RoleSwitchController, :update)
            get("/settings/export", unquote(screen.(WorkspaceController)), :export)
            get("/audit/export.csv", unquote(screen.(AuditController)), :export)
            get("/export/:list", unquote(screen.(WorkspaceExportController)), :show)
          end
        end
      end

    invitation_routes =
      if workspaces? do
        quote do
          get("/invitations/:token", unquote(screen.(InvitationController)), :show)
          post("/invitations/:token/accept", unquote(screen.(InvitationController)), :accept)
          post("/invitations/:token/register", unquote(screen.(InvitationController)), :register)
        end
      end

    # Enterprise SSO sign-in (ID-14) is per workspace, so it only exists with
    # workspaces.
    sso_routes =
      if workspaces? do
        quote do
          post("/sso/start", unquote(screen.(SsoController)), :start)
          get("/sso/callback", unquote(screen.(SsoController)), :callback)
        end
      end

    quote do
      ## Profile pictures people uploaded

      scope "/" do
        pipe_through(:browser)

        get("/avatars/:user_id/:name", unquote(screen.(AvatarController)), :show)
      end

      ## Sign in, register, reset

      scope "/" do
        pipe_through([:browser, :redirect_if_user_is_authenticated])

        live_session :redirect_if_user_is_authenticated,
          on_mount: [
            {Dwarpal.Auth.LiveHooks, :redirect_if_authenticated},
            {Dwarpal.Auth.LiveHooks, :set_locale}
          ] do
          live("/users/register", unquote(screen.(UserLive.Registration)), :new)
          live("/users/log-in", unquote(screen.(UserLive.Login)), :new)
          live("/users/log-in/:token", unquote(screen.(UserLive.MagicLink)), :new)
          live("/users/reset-password", unquote(screen.(UserLive.ForgotPassword)), :new)
          live("/users/reset-password/:token", unquote(screen.(UserLive.ResetPassword)), :edit)
        end
      end

      ## Your account (and your workspaces)

      scope "/" do
        pipe_through([:browser, :require_authenticated_user])

        live_session :require_authenticated_user,
          on_mount: [
            {Dwarpal.Auth.LiveHooks, :require_authenticated},
            {Dwarpal.Auth.LiveHooks, :set_locale}
          ] do
          live("/users/confirm-identity", unquote(screen.(UserLive.ConfirmIdentity)), :new)

          live(
            "/users/confirm-identity/:token",
            unquote(screen.(UserLive.ConfirmIdentity)),
            :link
          )

          live("/users/settings", unquote(screen.(UserLive.Settings)), :overview)
          live("/users/settings/security", unquote(screen.(UserLive.Settings)), :security)
          live("/users/settings/data", unquote(screen.(UserLive.Settings)), :data)
          live("/users/settings/two-factor", unquote(screen.(UserLive.TwoFactorSetup)), :edit)
          live("/users/settings/passkeys", unquote(screen.(UserLive.Passkeys)), :index)
          live("/users/settings/api-tokens", unquote(screen.(UserLive.ApiTokens)), :index)
          live("/users/sessions", unquote(screen.(UserLive.Sessions)), :index)
          live("/users/notifications", unquote(screen.(UserLive.Notifications)), :index)

          live(
            "/users/settings/notifications",
            unquote(screen.(UserLive.Notifications)),
            :preferences
          )

          unquote(workspace_list)
        end

        post(
          "/users/settings/password",
          unquote(screen.(UserSettingsController)),
          :update_password
        )

        get(
          "/users/settings/confirm-email/:token",
          unquote(screen.(UserSettingsController)),
          :confirm_email
        )

        get("/users/settings/export", unquote(screen.(UserSettingsController)), :export)

        post(
          "/users/settings/delete",
          unquote(screen.(UserSettingsController)),
          :request_deletion
        )

        post(
          "/users/settings/delete/cancel",
          unquote(screen.(UserSettingsController)),
          :cancel_deletion
        )

        # Viewing the app as another user, for support (AD-03).
        post("/impersonate/:user_id", unquote(screen.(ImpersonationController)), :create)
        delete("/impersonation", unquote(screen.(ImpersonationController)), :delete)
      end

      unquote(admin_scope)

      unquote(workspace_scope)

      ## Social sign-in, invitations, sign out, email confirmation

      scope "/" do
        pipe_through([:browser])

        get("/auth/:provider", unquote(screen.(UserOAuthController)), :request)
        get("/auth/:provider/callback", unquote(screen.(UserOAuthController)), :callback)

        unquote(sso_routes)

        unquote(invitation_routes)

        post("/users/log-in", unquote(screen.(UserSessionController)), :create)
        get("/users/two-factor", unquote(screen.(UserSessionController)), :two_factor)
        post("/users/two-factor", unquote(screen.(UserSessionController)), :verify_two_factor)
        post("/users/passkey", unquote(screen.(UserSessionController)), :passkey)
        delete("/users/log-out", unquote(screen.(UserSessionController)), :delete)
        post("/users/enable-sign-in", @@WEB_MODULE@@.EnableSignInController, :create)

        live_session :current_user,
          on_mount: [
            {Dwarpal.Auth.LiveHooks, :mount_current_scope},
            {Dwarpal.Auth.LiveHooks, :set_locale}
          ] do
          live("/users/confirm", unquote(screen.(UserLive.ConfirmationInstructions)), :new)
          live("/users/confirm/:token", unquote(screen.(UserLive.Confirmation)), :edit)
          live("/users/enable-sign-in/:token", unquote(screen.(UserLive.EnableSignIn)), :new)
        end
      end

      ## API tokens (AT-02, TK-01). The :api and :api_authenticated pipelines
      ## are defined in your Router; `mix dwarpal.install` adds them.

      scope "/api" do
        pipe_through(:api)

        post("/tokens", unquote(screen.(UserApiTokenController)), :create)
        post("/tokens/refresh", unquote(screen.(UserApiTokenController)), :refresh)
        get("/jwks", unquote(screen.(UserApiTokenController)), :jwks)
      end

      scope "/api" do
        pipe_through([:api, :api_authenticated])

        get("/me", unquote(screen.(UserApiTokenController)), :me, private: %{dwarpal_scope: :any})
      end
    end
  end

  # A host-based resolver builds paths with no slug, and the slug resolver can
  # only read one from the path, so the other pairing answers every page with 404.
  defp check_workspace_path!(resolver, path) do
    slug? = String.contains?(path, ":slug")

    cond do
      resolver in [Dwarpal.Workspaces.Resolver.Subdomain, Dwarpal.Workspaces.Resolver.Hosts] and
          slug? ->
        raise ArgumentError,
              "#{inspect(resolver)} needs dwarpal_routes(workspace_path: \"/\"), got #{inspect(path)}"

      resolver in [nil, Dwarpal.Workspaces.Resolver.Slug] and not slug? ->
        raise ArgumentError,
              "dwarpal_routes(workspace_path: #{inspect(path)}) has no :slug. Set " <>
                "`workspace: [resolver: ...]` in config/config.exs to a resolver that reads the host"

      true ->
        :ok
    end
  end

  @doc false
  # Every screen an app may replace.
  def screens do
    [
      AdminLive.Audit,
      AdminLive.Email,
      AdminLive.Features,
      AdminLive.General,
      AdminLive.Overview,
      AdminLive.Roles,
      AdminLive.Security,
      AdminLive.Social,
      AdminLive.Users,
      AdminLive.WorkspaceNew,
      AdminLive.WorkspaceShow,
      AdminLive.Workspaces,
      AuditController,
      AvatarController,
      ExportController,
      ImpersonationController,
      InvitationController,
      SsoController,
      UserApiTokenController,
      UserLive.ApiTokens,
      UserLive.ConfirmIdentity,
      UserLive.Confirmation,
      UserLive.ConfirmationInstructions,
      UserLive.ForgotPassword,
      UserLive.Login,
      UserLive.MagicLink,
      UserLive.Notifications,
      UserLive.Passkeys,
      UserLive.Registration,
      UserLive.ResetPassword,
      UserLive.Sessions,
      UserLive.Settings,
      UserLive.TwoFactorSetup,
      UserOAuthController,
      UserSessionController,
      UserSettingsController,
      WorkspaceController,
      WorkspaceExportController,
      WorkspaceLive.ApiKeys,
      WorkspaceLive.Apps,
      WorkspaceLive.Audit,
      WorkspaceLive.CustomDomains,
      WorkspaceLive.Dashboard,
      WorkspaceLive.DepartmentForm,
      WorkspaceLive.DepartmentShow,
      WorkspaceLive.Departments,
      WorkspaceLive.Domains,
      WorkspaceLive.Index,
      WorkspaceLive.Invitations,
      WorkspaceLive.Members,
      WorkspaceLive.New,
      WorkspaceLive.RoleForm,
      WorkspaceLive.Roles,
      WorkspaceLive.Settings,
      WorkspaceLive.Sso,
      WorkspaceLive.Webhooks
    ]
  end

  @doc false
  # `WorkspaceLive.Members` is `:workspace_members`.
  def screen_name(module) do
    module
    |> Module.split()
    |> Enum.reject(&(&1 == "Elixir"))
    |> Enum.map_join("_", &(&1 |> String.replace_suffix("Live", "") |> Macro.underscore()))
    |> String.to_atom()
  end
end
