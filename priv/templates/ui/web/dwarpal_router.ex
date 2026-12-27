defmodule @@WEB_MODULE@@.DwarpalRouter do
  @moduledoc """
  The routes of the Dwarpal screens, kept in your app so you can edit them.

  In your router, after the `:browser` pipeline, add:

      import @@WEB_MODULE@@.DwarpalRouter
      dwarpal_routes()

  The router needs `import Dwarpal.Auth` and `import Dwarpal.Workspaces.Plugs`,
  and the `:browser` pipeline needs `plug :fetch_current_scope_for_user` and
  `plug Dwarpal.Locale`. `mix dwarpal.install` adds them.

  An app with no workspaces calls `dwarpal_routes(:none)`, and one with a
  personal workspace per user `dwarpal_routes(:personal)`: both get sign-in and
  the account screens only. A personal-workspace app builds its own pages with
  `fetch_current_workspace`, which needs `import Dwarpal.Workspaces.Plugs`.
  """

  @doc """
  Defines sign-in, account, workspace, member and invitation routes.

  With `:none` or `:personal` (see `Dwarpal.Tenancy`) the workspace, member and
  invitation routes are left out.
  """
  defmacro dwarpal_routes(tenancy \\ :workspaces) do
    workspaces? = Dwarpal.Tenancy.workspace_screens?(tenancy)

    # `config :dwarpal, admin: [path: "/ops"]` moves the admin screens, and
    # `path: false` leaves them out.
    admin_path = :dwarpal |> Application.get_env(:admin, []) |> Keyword.get(:path, "/admin")

    workspace_list =
      if workspaces? do
        quote do
          live("/workspaces", WorkspaceLive.Index, :index)
          live("/workspaces/new", WorkspaceLive.New, :new)
        end
      end

    # The platform admin console's workspace screen only exists where there are
    # workspaces to administer (AD-02).
    admin_workspace_list =
      if workspaces? do
        quote do
          live("/workspaces", AdminLive.Workspaces, :index)
          live("/workspaces/new", AdminLive.WorkspaceNew, :new)
          live("/workspaces/:id", AdminLive.WorkspaceShow, :show)
        end
      end

    admin_scope =
      if admin_path do
        quote do
          ## Platform admin console (AD-02). Each screen guards itself with a
          ## platform permission (see the LiveView's own on_mount).

          scope unquote(admin_path), @@WEB_MODULE@@ do
            pipe_through([:browser, :require_authenticated_user])

            live_session :admin,
              on_mount: [
                {Dwarpal.Auth.LiveHooks, :require_authenticated},
                {Dwarpal.Auth.LiveHooks, :set_locale}
              ] do
              live("/", AdminLive.Overview, :index)
              live("/users", AdminLive.Users, :index)
              live("/features", AdminLive.Features, :index)
              live("/roles", AdminLive.Roles, :index)
              live("/general", AdminLive.General, :index)
              live("/social", AdminLive.Social, :index)
              live("/security", AdminLive.Security, :index)
              live("/email", AdminLive.Email, :index)
              live("/audit", AdminLive.Audit, :index)
              unquote(admin_workspace_list)
            end
          end
        end
      end

    workspace_scope =
      if workspaces? do
        quote do
          ## Inside a workspace: everything lives under /w/:slug

          scope "/w/:slug", @@WEB_MODULE@@ do
            pipe_through([:browser, :require_authenticated_user, :fetch_current_workspace])

            live_session :workspace,
              on_mount: [
                {Dwarpal.Auth.LiveHooks, :require_authenticated},
                {Dwarpal.Auth.LiveHooks, :require_workspace},
                {Dwarpal.Auth.LiveHooks, :set_locale}
              ] do
              live("/", WorkspaceLive.Dashboard, :show)
              live("/notifications", UserLive.Notifications, :workspace)
              live("/settings", WorkspaceLive.Settings, :general)
              live("/settings/overrides", WorkspaceLive.Settings, :overrides)
              live("/settings/data", WorkspaceLive.Settings, :data)
              live("/settings/danger", WorkspaceLive.Settings, :danger)
              live("/members", WorkspaceLive.Members, :index)
              live("/roles", WorkspaceLive.Roles, :index)
              live("/roles/new", WorkspaceLive.RoleForm, :new)
              live("/roles/:id/edit", WorkspaceLive.RoleForm, :edit)
              # @@IF departments@@
              live("/departments", WorkspaceLive.Departments, :index)
              live("/departments/reporting", WorkspaceLive.Departments, :reporting)
              live("/departments/new", WorkspaceLive.DepartmentForm, :new)
              live("/departments/:id/edit", WorkspaceLive.DepartmentForm, :edit)
              live("/departments/:id", WorkspaceLive.DepartmentShow, :members)
              live("/departments/:id/roles", WorkspaceLive.DepartmentShow, :roles)
              # @@END departments@@
              live("/invitations", WorkspaceLive.Invitations, :index)
              live("/domains", WorkspaceLive.Domains, :index)
              live("/custom-domains", WorkspaceLive.CustomDomains, :index)
              live("/apps", WorkspaceLive.Apps, :index)
              live("/audit", WorkspaceLive.Audit, :index)
              live("/sso", WorkspaceLive.Sso, :index)
              live("/webhooks", WorkspaceLive.Webhooks, :index)
              live("/api-keys", WorkspaceLive.ApiKeys, :index)
            end

            # File downloads, so plain controller routes rather than LiveViews.
            get("/settings/export", WorkspaceController, :export)
            get("/audit/export.csv", AuditController, :export)
          end
        end
      end

    invitation_routes =
      if workspaces? do
        quote do
          get("/invitations/:token", InvitationController, :show)
          post("/invitations/:token/accept", InvitationController, :accept)
          post("/invitations/:token/register", InvitationController, :register)
        end
      end

    # Enterprise SSO sign-in (ID-14) is per workspace, so it only exists with
    # workspaces.
    sso_routes =
      if workspaces? do
        quote do
          post("/sso/start", SsoController, :start)
          get("/sso/callback", SsoController, :callback)
        end
      end

    quote do
      ## Profile pictures people uploaded

      scope "/", @@WEB_MODULE@@ do
        pipe_through(:browser)

        get("/avatars/:user_id/:name", AvatarController, :show)
      end

      ## Sign in, register, reset

      scope "/", @@WEB_MODULE@@ do
        pipe_through([:browser, :redirect_if_user_is_authenticated])

        live_session :redirect_if_user_is_authenticated,
          on_mount: [
            {Dwarpal.Auth.LiveHooks, :redirect_if_authenticated},
            {Dwarpal.Auth.LiveHooks, :set_locale}
          ] do
          live("/users/register", UserLive.Registration, :new)
          live("/users/log-in", UserLive.Login, :new)
          live("/users/log-in/:token", UserLive.MagicLink, :new)
          live("/users/reset-password", UserLive.ForgotPassword, :new)
          live("/users/reset-password/:token", UserLive.ResetPassword, :edit)
        end
      end

      ## Your account (and your workspaces)

      scope "/", @@WEB_MODULE@@ do
        pipe_through([:browser, :require_authenticated_user])

        live_session :require_authenticated_user,
          on_mount: [
            {Dwarpal.Auth.LiveHooks, :require_authenticated},
            {Dwarpal.Auth.LiveHooks, :set_locale}
          ] do
          live("/users/confirm-identity", UserLive.ConfirmIdentity, :new)
          live("/users/confirm-identity/:token", UserLive.ConfirmIdentity, :link)
          live("/users/settings", UserLive.Settings, :overview)
          live("/users/settings/security", UserLive.Settings, :security)
          live("/users/settings/data", UserLive.Settings, :data)
          live("/users/settings/two-factor", UserLive.TwoFactorSetup, :edit)
          live("/users/settings/passkeys", UserLive.Passkeys, :index)
          live("/users/settings/api-tokens", UserLive.ApiTokens, :index)
          live("/users/sessions", UserLive.Sessions, :index)
          live("/users/notifications", UserLive.Notifications, :index)
          live("/users/settings/notifications", UserLive.Notifications, :preferences)
          unquote(workspace_list)
        end

        post("/users/settings/password", UserSettingsController, :update_password)
        get("/users/settings/confirm-email/:token", UserSettingsController, :confirm_email)
        get("/users/settings/export", UserSettingsController, :export)
        post("/users/settings/delete", UserSettingsController, :request_deletion)
        post("/users/settings/delete/cancel", UserSettingsController, :cancel_deletion)

        # Viewing the app as another user, for support (AD-03).
        post("/impersonate/:user_id", ImpersonationController, :create)
        delete("/impersonation", ImpersonationController, :delete)
      end

      unquote(admin_scope)

      unquote(workspace_scope)

      ## Social sign-in, invitations, sign out, email confirmation

      scope "/", @@WEB_MODULE@@ do
        pipe_through([:browser])

        get("/auth/:provider", UserOAuthController, :request)
        get("/auth/:provider/callback", UserOAuthController, :callback)

        unquote(sso_routes)

        unquote(invitation_routes)

        post("/users/log-in", UserSessionController, :create)
        get("/users/two-factor", UserSessionController, :two_factor)
        post("/users/two-factor", UserSessionController, :verify_two_factor)
        post("/users/passkey", UserSessionController, :passkey)
        delete("/users/log-out", UserSessionController, :delete)

        live_session :current_user,
          on_mount: [
            {Dwarpal.Auth.LiveHooks, :mount_current_scope},
            {Dwarpal.Auth.LiveHooks, :set_locale}
          ] do
          live("/users/confirm", UserLive.ConfirmationInstructions, :new)
          live("/users/confirm/:token", UserLive.Confirmation, :edit)
        end
      end

      ## API tokens (AT-02, TK-01). The :api and :api_authenticated pipelines
      ## are defined in your Router; `mix dwarpal.install` adds them.

      scope "/api", @@WEB_MODULE@@ do
        pipe_through(:api)

        post("/tokens", UserApiTokenController, :create)
        post("/tokens/refresh", UserApiTokenController, :refresh)
        get("/jwks", UserApiTokenController, :jwks)
      end

      scope "/api", @@WEB_MODULE@@ do
        pipe_through([:api, :api_authenticated])

        get("/me", UserApiTokenController, :me, private: %{dwarpal_scope: :any})
      end
    end
  end
end
