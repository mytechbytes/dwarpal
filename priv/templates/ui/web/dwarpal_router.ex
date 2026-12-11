defmodule @@WEB_MODULE@@.DwarpalRouter do
  @moduledoc """
  The routes of the Dwarpal screens, kept in your app so you can edit them.

  In your router, after the `:browser` pipeline, add:

      import @@WEB_MODULE@@.DwarpalRouter
      dwarpal_routes()

  The router needs `import Dwarpal.Auth` and `import Dwarpal.Workspaces.Plugs`,
  and the `:browser` pipeline needs `plug :fetch_current_scope_for_user` and
  `plug Dwarpal.Locale`. `mix dwarpal.install` adds them.
  """

  @doc "Defines sign-in, account, workspace, member and invitation routes."
  defmacro dwarpal_routes do
    quote do
      ## Sign in, register, reset

      scope "/", @@WEB_MODULE@@ do
        pipe_through [:browser, :redirect_if_user_is_authenticated]

        live_session :redirect_if_user_is_authenticated,
          on_mount: [
            {Dwarpal.Auth.LiveHooks, :redirect_if_authenticated},
            {Dwarpal.Auth.LiveHooks, :set_locale}
          ] do
          live "/users/register", UserLive.Registration, :new
          live "/users/log-in", UserLive.Login, :new
          live "/users/log-in/:token", UserLive.MagicLink, :new
          live "/users/reset-password", UserLive.ForgotPassword, :new
          live "/users/reset-password/:token", UserLive.ResetPassword, :edit
        end
      end

      ## Your account and your workspaces

      scope "/", @@WEB_MODULE@@ do
        pipe_through [:browser, :require_authenticated_user]

        live_session :require_authenticated_user,
          on_mount: [
            {Dwarpal.Auth.LiveHooks, :require_authenticated},
            {Dwarpal.Auth.LiveHooks, :set_locale}
          ] do
          live "/users/settings", UserLive.Settings, :edit
          live "/users/sessions", UserLive.Sessions, :index
          live "/workspaces", WorkspaceLive.Index, :index
          live "/workspaces/new", WorkspaceLive.New, :new
        end

        post "/users/settings/password", UserSettingsController, :update_password
        get "/users/settings/confirm-email/:token", UserSettingsController, :confirm_email
      end

      ## Inside a workspace: everything lives under /w/:slug

      scope "/w/:slug", @@WEB_MODULE@@ do
        pipe_through [:browser, :require_authenticated_user, :fetch_current_workspace]

        live_session :workspace,
          on_mount: [
            {Dwarpal.Auth.LiveHooks, :require_authenticated},
            {Dwarpal.Auth.LiveHooks, :require_workspace},
            {Dwarpal.Auth.LiveHooks, :set_locale}
          ] do
          live "/", WorkspaceLive.Dashboard, :show
          live "/settings", WorkspaceLive.Settings, :edit
          live "/members", WorkspaceLive.Members, :index
          live "/roles", WorkspaceLive.Roles, :index
          live "/invitations", WorkspaceLive.Invitations, :index
          live "/apps", WorkspaceLive.Apps, :index
        end
      end

      ## Social sign-in, invitations, sign out, email confirmation

      scope "/", @@WEB_MODULE@@ do
        pipe_through [:browser]

        get "/auth/:provider", UserOAuthController, :request
        get "/auth/:provider/callback", UserOAuthController, :callback

        get "/invitations/:token", InvitationController, :show
        post "/invitations/:token/accept", InvitationController, :accept
        post "/invitations/:token/register", InvitationController, :register

        post "/users/log-in", UserSessionController, :create
        delete "/users/log-out", UserSessionController, :delete

        live_session :current_user,
          on_mount: [
            {Dwarpal.Auth.LiveHooks, :mount_current_scope},
            {Dwarpal.Auth.LiveHooks, :set_locale}
          ] do
          live "/users/confirm", UserLive.ConfirmationInstructions, :new
          live "/users/confirm/:token", UserLive.Confirmation, :edit
        end
      end
    end
  end
end
