defmodule GuestbookWeb.Router do
  use GuestbookWeb, :router

  import GuestbookWeb.DwarpalRouter
  import Dwarpal.Auth

  pipeline :api_authenticated do
    plug :fetch_api_token
    plug :require_authenticated_api
  end

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {GuestbookWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_scope_for_user
    plug Dwarpal.Locale
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  dwarpal_routes(:none)

  scope "/", GuestbookWeb do
    pipe_through :browser

    get "/", PageController, :home
  end

  scope "/", GuestbookWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :guestbook,
      on_mount: [
        {Dwarpal.Auth.LiveHooks, :require_authenticated},
        {Dwarpal.Auth.LiveHooks, :set_locale}
      ] do
      live "/guestbook", EntryLive
    end
  end

  # Other scopes may use custom stacks.
  # scope "/api", GuestbookWeb do
  #   pipe_through :api
  # end

  # Enable Swoosh mailbox preview in development
  if Application.compile_env(:guestbook, :dev_routes) do
    scope "/dev" do
      pipe_through :browser

      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
