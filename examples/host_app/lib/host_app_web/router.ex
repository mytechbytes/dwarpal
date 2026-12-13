defmodule HostAppWeb.Router do
  use HostAppWeb, :router

  import Dwarpal.Auth
  import Dwarpal.Workspaces.Plugs
  import HostAppWeb.DwarpalRouter

  pipeline :browser do
    plug(:accepts, ["html"])
    plug(:fetch_session)
    plug(:fetch_live_flash)
    plug(:put_root_layout, html: {HostAppWeb.Layouts, :root})
    plug(:protect_from_forgery)
    plug(:put_secure_browser_headers)
    plug(:fetch_current_scope_for_user)
    plug(Dwarpal.Locale)
  end

  pipeline :api do
    plug(:accepts, ["json"])
  end

  # Bearer-authenticated API (AT-02, TK-01). A pipeline decides which
  # credentials it accepts by which plug it runs (AT-03): :browser reads the
  # session cookie, this one reads an Authorization: Bearer token.
  pipeline :api_authenticated do
    plug(:fetch_api_token)
    plug(:require_authenticated_api)
  end

  # A workspace with nothing in the URL: the signed-in user's own.
  pipeline :personal_workspace do
    plug(:fetch_current_workspace, resolver: Dwarpal.Workspaces.Resolver.Personal)
  end

  scope "/", HostAppWeb do
    pipe_through(:browser)

    get("/", PageController, :home)
  end

  # Sign in, account, workspace, member and invitation screens.
  dwarpal_routes()

  ## The apps of this host

  scope "/w/:slug", HostAppWeb do
    pipe_through([:browser, :require_authenticated_user, :fetch_current_workspace])

    # Each app's routes are guarded by the app, so a workspace that has it
    # switched off gets a clear "not enabled" page.
    live_session :invoices_app,
      on_mount: [
        {Dwarpal.Auth.LiveHooks, :require_authenticated},
        {Dwarpal.Auth.LiveHooks, :require_workspace},
        {Dwarpal.Auth.LiveHooks, {:require_app, :invoices}},
        {Dwarpal.Auth.LiveHooks, {:require_permission, "invoice:read"}},
        {Dwarpal.Auth.LiveHooks, :set_locale}
      ] do
      live("/invoices", InvoiceLive.Index, :index)
    end

    live_session :reports_app,
      on_mount: [
        {Dwarpal.Auth.LiveHooks, :require_authenticated},
        {Dwarpal.Auth.LiveHooks, :require_workspace},
        {Dwarpal.Auth.LiveHooks, {:require_app, :reports}},
        {Dwarpal.Auth.LiveHooks, {:require_permission, "report:read"}},
        {Dwarpal.Auth.LiveHooks, :set_locale}
      ] do
      live("/reports", ReportLive.Index, :index)
    end
  end

  ## A personal workspace, found without a slug in the URL

  scope "/me", HostAppWeb do
    pipe_through([:browser, :require_authenticated_user, :personal_workspace])

    get("/", PersonalController, :show)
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
      pipe_through(:browser)

      live_dashboard("/dashboard", metrics: HostAppWeb.Telemetry)
      forward("/mailbox", Plug.Swoosh.MailboxPreview)
    end
  end
end
