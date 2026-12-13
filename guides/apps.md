# Apps

If several products run on one platform, declare each as an app. A workspace
switches each on or off, and an app's permissions count only while it is on.

```elixir
config :dwarpal,
  apps: [
    invoices: [name: "Invoices", permissions: ["invoice:read", "invoice:create"], default: true],
    reports: [name: "Reports", permissions: ["report:read"], default: false]
  ]
```

- `default` decides whether a workspace with no saved choice has the app on.
  Only choices are stored, so adding an app needs no backfill.
- Roles grant the app's permissions as usual. Switching an app off takes away
  what those permissions allowed, even for `:all` roles and even in code that
  never mentions the app: `Dwarpal.can?/2` does it for you.
- Data is kept when an app is switched off; switching it back on restores
  everything.
- An app may not own `members:manage` or `apps:manage`.

## Switching

Anyone with `apps:manage` (owner and admin by default):

```elixir
Dwarpal.Apps.enable(scope, "reports")
Dwarpal.Apps.disable(scope, "reports")
Dwarpal.Apps.list(scope)   # every app with `enabled?`
```

Pages that are open follow a switch at once.

## Guarding routes

```elixir
scope "/w/:slug", MyAppWeb do
  pipe_through [:browser, :require_authenticated_user, :fetch_current_workspace]

  # Controllers: plug :require_app, :reports

  live_session :reports,
    on_mount: [
      {Dwarpal.Auth.LiveHooks, :require_authenticated},
      {Dwarpal.Auth.LiveHooks, :require_workspace},
      {Dwarpal.Auth.LiveHooks, {:require_app, :reports}},
      {Dwarpal.Auth.LiveHooks, {:require_permission, "report:read"}}
    ] do
    live "/reports", ReportLive
  end
end
```

A switched-off app raises `Dwarpal.Apps.NotEnabledError`, a 403 that names the
app. Render a helpful page for it in your `ErrorHTML` (see the sample app).
Hide links with `Dwarpal.Components.app_enabled/1`.

A workspace's plan can limit which apps may be switched on: `enable/2` refuses an
app outside the plan with `{:error, :app_not_in_plan}`. See [Plan
limits](plans.md).
