defmodule TeamTasksWeb.Router do
  use TeamTasksWeb, :router

  import TeamTasksWeb.DwarpalRouter
  import Dwarpal.Workspaces.Plugs
  import Dwarpal.Auth

  pipeline :api_authenticated do
    plug :fetch_api_token
    plug :require_authenticated_api
  end

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {TeamTasksWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_scope_for_user
    plug Dwarpal.Locale
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  dwarpal_routes()

  scope "/", TeamTasksWeb do
    pipe_through :browser

    get "/", PageController, :home
  end

  scope "/w/:slug", TeamTasksWeb do
    pipe_through [:browser, :require_authenticated_user, :fetch_current_workspace]

    live_session :tasks,
      on_mount: [
        {Dwarpal.Auth.LiveHooks, :require_authenticated},
        {Dwarpal.Auth.LiveHooks, :require_workspace},
        {Dwarpal.Auth.LiveHooks, :set_locale}
      ] do
      live "/tasks", TaskLive
    end
  end

  # Other scopes may use custom stacks.
  # scope "/api", TeamTasksWeb do
  #   pipe_through :api
  # end

  # Enable Swoosh mailbox preview in development
  if Application.compile_env(:team_tasks, :dev_routes) do
    scope "/dev" do
      pipe_through :browser

      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
