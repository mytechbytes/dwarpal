defmodule HostAppWeb.Router do
  use HostAppWeb, :router

  import Dwarpal.Auth
  import Dwarpal.Workspaces.Plugs

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {HostAppWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_scope_for_user
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", HostAppWeb do
    pipe_through :browser

    get "/", PageController, :home
  end

  ## Authentication routes

  scope "/", HostAppWeb do
    pipe_through [:browser, :redirect_if_user_is_authenticated]

    live_session :redirect_if_user_is_authenticated,
      on_mount: [{Dwarpal.Auth.LiveHooks, :redirect_if_authenticated}] do
      live "/users/register", UserLive.Registration, :new
      live "/users/log-in", UserLive.Login, :new
      live "/users/log-in/:token", UserLive.MagicLink, :new
      live "/users/reset-password", UserLive.ForgotPassword, :new
      live "/users/reset-password/:token", UserLive.ResetPassword, :edit
    end
  end

  scope "/", HostAppWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :require_authenticated_user,
      on_mount: [{Dwarpal.Auth.LiveHooks, :require_authenticated}] do
      live "/users/settings", UserLive.Settings, :edit
      live "/workspaces", WorkspaceLive.Index, :index
      live "/workspaces/new", WorkspaceLive.New, :new
    end

    post "/users/settings/password", UserSettingsController, :update_password
    get "/users/settings/confirm-email/:token", UserSettingsController, :confirm_email
  end

  # Everything inside a workspace lives under /w/:slug.
  scope "/w/:slug", HostAppWeb do
    pipe_through [:browser, :require_authenticated_user, :fetch_current_workspace]

    live_session :workspace,
      on_mount: [
        {Dwarpal.Auth.LiveHooks, :require_authenticated},
        {Dwarpal.Auth.LiveHooks, :require_workspace}
      ] do
      live "/", WorkspaceLive.Dashboard, :show
      live "/settings", WorkspaceLive.Settings, :edit
      live "/members", WorkspaceLive.Members, :index
      live "/invitations", WorkspaceLive.Invitations, :index
      live "/apps", WorkspaceLive.Apps, :index
    end

    # Each app's routes are guarded by the app, so a workspace that has it
    # switched off gets a clear "not enabled" page.
    live_session :invoices_app,
      on_mount: [
        {Dwarpal.Auth.LiveHooks, :require_authenticated},
        {Dwarpal.Auth.LiveHooks, :require_workspace},
        {Dwarpal.Auth.LiveHooks, {:require_app, :invoices}},
        {Dwarpal.Auth.LiveHooks, {:require_permission, "invoice:read"}}
      ] do
      live "/invoices", InvoiceLive.Index, :index
    end

    live_session :reports_app,
      on_mount: [
        {Dwarpal.Auth.LiveHooks, :require_authenticated},
        {Dwarpal.Auth.LiveHooks, :require_workspace},
        {Dwarpal.Auth.LiveHooks, {:require_app, :reports}},
        {Dwarpal.Auth.LiveHooks, {:require_permission, "report:read"}}
      ] do
      live "/reports", ReportLive.Index, :index
    end
  end

  scope "/", HostAppWeb do
    pipe_through [:browser]

    get "/auth/:provider", UserOAuthController, :request
    get "/auth/:provider/callback", UserOAuthController, :callback

    get "/invitations/:token", InvitationController, :show
    post "/invitations/:token/accept", InvitationController, :accept
    post "/invitations/:token/register", InvitationController, :register

    post "/users/log-in", UserSessionController, :create
    delete "/users/log-out", UserSessionController, :delete

    live_session :current_user,
      on_mount: [{Dwarpal.Auth.LiveHooks, :mount_current_scope}] do
      live "/users/confirm", UserLive.ConfirmationInstructions, :new
      live "/users/confirm/:token", UserLive.Confirmation, :edit
    end
  end

  # Other scopes may use custom stacks.
  # scope "/api", HostAppWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:host_app, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: HostAppWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
