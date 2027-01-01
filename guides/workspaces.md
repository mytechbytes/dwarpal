# Workspaces and data isolation

A workspace is a tenant: the unit that owns data. A user can belong to many
workspaces. You can change the word shown to people with
`workspace: [label: "Organisation"]`.

## Finding the workspace of a request

By default a workspace lives at `/w/:slug` (change the prefix with
`workspace: [path_prefix: "/o"]`). Put `fetch_current_workspace` after
`require_authenticated_user` in a scope that has the slug in its path:

```elixir
scope "/w/:slug", MyAppWeb do
  pipe_through [:browser, :require_authenticated_user, :fetch_current_workspace]
  live "/", DashboardLive
end
```

It replaces `current_scope` with one that holds the workspace, the membership
and the permissions, loaded in one query, and remembers the workspace as the
user's last used one. A workspace that does not exist, or that the user does not
belong to, gives a 404 (`Dwarpal.Workspaces.NotFoundError`), so a user cannot
tell the two apart. After a rename, the old slug redirects to the new one.

In LiveViews add `{Dwarpal.Auth.LiveHooks, :require_workspace}`.

`Dwarpal.Workspaces.path/2` builds links: `Workspaces.path(workspace, "/members")`.

### Finding the workspace some other way

A **resolver** decides which workspace a request is for. It looks at the request
(the route parameters, the host, the path) and the signed-in user, and answers
with a slug. Dwarpal then loads the workspace with the membership check, so a
resolver can never let someone into a workspace they do not belong to.

- `Dwarpal.Workspaces.Resolver.Slug` reads `/w/:slug`. It is the default.
- `Dwarpal.Workspaces.Resolver.Personal` gives every user their own workspace
  with nothing in the URL. It is the default with `tenancy: :personal`.
- `Dwarpal.Workspaces.Resolver.CustomDomain` maps the request's host to the
  workspace that has verified it (WS-06, see below).
- Write your own for anything else (a subdomain scheme, say): a module with
  `resolve(request, user)` returning `{:ok, slug}` or `:none`.

Set one for the whole app with `workspace: [resolver: MyApp.TeamResolver]`, or
for one set of routes:

```elixir
pipeline :personal_workspace do
  plug :fetch_current_workspace, resolver: Dwarpal.Workspaces.Resolver.Personal
end

scope "/notes", MyAppWeb do
  pipe_through [:browser, :require_authenticated_user, :personal_workspace]
  get "/", NoteController, :index
end
```

In a LiveView session, use
`{Dwarpal.Auth.LiveHooks, {:require_workspace, resolver: Dwarpal.Workspaces.Resolver.Personal}}`.

`Dwarpal.Workspaces.path/2` follows the resolver: with personal workspaces
`path(workspace, "/notes")` is just `"/notes"`.

With the personal resolver the workspace is created the first time it is
needed, so people who signed up before you switched to personal workspaces get
theirs on their next request. Someone whose email is not yet verified has none,
and the request is a 404.

### Custom domains (WS-06)

A workspace can serve on its own hostname, e.g. `app.acme.com` instead of
`/w/acme`. A member with `members:manage` claims the host, proves control with a
DNS TXT record, and from then on requests on that host resolve to the workspace:

```elixir
{:ok, d} = Dwarpal.Workspaces.CustomDomains.claim(scope, "app.acme.com")
# Publish a DNS TXT record on app.acme.com: dwarpal-verify=<d.verification_token>
{:ok, d} = Dwarpal.Workspaces.CustomDomains.verify(scope, d.id)
```

A host routes nothing until it is verified, and a verified host belongs to
exactly one workspace (several may claim it; first to prove control wins). The
feature is off until `custom_domains.enabled` (config, or the `Dwarpal.Settings`
flag); turning it off stops routing. The generated **Custom domains** screen
(`/w/:slug/custom-domains`) does the claim/verify/remove. This is **not**
join-by-domain (IN-04): that matches *email* domains to admit users; this maps
*hosts* to workspaces for routing. See [the domains guide](domains.md) for IN-04.

`Dwarpal.Workspaces.Resolver.CustomDomain` resolves a verified host to its
workspace and answers `:none` for any other host, so you chain it ahead of the
slug resolver, which keeps serving your primary host:

```elixir
defmodule MyAppWeb.WorkspaceResolver do
  @behaviour Dwarpal.Workspaces.Resolver
  alias Dwarpal.Workspaces.Resolver.{CustomDomain, Slug}

  @impl true
  def resolve(request, user) do
    case CustomDomain.resolve(request, user) do
      {:ok, slug} -> {:ok, slug}
      :none -> Slug.resolve(request, user)
    end
  end

  @impl true
  def path(workspace, rest), do: Slug.path(workspace, rest)
end
```

Set it with `workspace: [resolver: MyAppWeb.WorkspaceResolver]`. Dwarpal does not
issue TLS certificates — point the host at your app and let your proxy or CDN
terminate TLS. Membership is still checked when the scope loads, so mapping a
host to a workspace never grants access on its own.

## Links to a workspace on another host

`Dwarpal.Workspaces.path/2` gives a path, which works on the host the page is
on. A resolver that serves each workspace on its own host also defines
`origin/1`:

```elixir
@impl true
def origin(%{slug: slug}), do: origin(slug)
def origin(slug), do: "https://#{slug}.myapp.com"
```

Then use:

- `Dwarpal.Workspaces.url/2` for a full address, as in an email.
- `Dwarpal.Workspaces.link/2` on a page that may be on another host, such as a
  list of workspaces.

Dwarpal's own screens, notification emails and redirects use the origin. Keep
the paths you give `Dwarpal.Notifications.notify/3` as they are; the host is
added when the notification is sent or opened.

## Each workspace on its own subdomain

An app that sets nothing keeps `/w/:slug`. To serve `acme.myapp.com/members`
instead:

```elixir
# config/config.exs
config :dwarpal,
  workspace: [
    resolver: Dwarpal.Workspaces.Resolver.Subdomain,
    dashboard_path: "/dashboard",
    subdomain: [base: "myapp.com", reserved: ["www"]]
  ]

# router.ex
dwarpal_routes(workspace_path: "/")

# endpoint.ex, before the router
plug Dwarpal.Workspaces.LegacyPaths
```

Move your own `/w/:slug` routes to `/` as well. You also need DNS and a
certificate for `*.myapp.com`, session cookies shared across the subdomains, and
`check_origin` that allows them. A workspace page asked for on the main domain
goes to `/workspaces`.

## Creating and managing workspaces

```elixir
{:ok, workspace} = Dwarpal.Workspaces.create_workspace(user, %{name: "Acme", slug: "acme"})
Dwarpal.Workspaces.list_workspaces(user)
Dwarpal.Workspaces.update_workspace(scope, %{name: "Acme Traders"})
```

The creator becomes the owner. Slugs are 3 to 40 characters of `a-z`, `0-9` and
single hyphens, and a reserved list (such as `admin` or `api`) is refused. Set
`workspace: [personal_workspace: true]` to give each user a workspace of their
own when their email is verified.

React to events with `config :dwarpal, callbacks: MyApp.DwarpalCallbacks`
(`Dwarpal.Callbacks`): workspace created, member joined, member removed. A
callback that raises is logged and does not undo the change.

## Lifecycle: suspend, delete, restore, purge

A workspace has a `status` (`"active"` or `"suspended"`) and a soft-delete
timestamp.

```elixir
# The owner (the `workspace:delete` permission) soft-deletes their workspace.
{:ok, _} = Dwarpal.Workspaces.soft_delete_workspace(scope)

# It is hidden at once: it stops resolving and leaves list_workspaces/1. The
# owner can still see and restore it within the retention window.
Dwarpal.Workspaces.list_deleted_workspaces(user)
{:ok, _} = Dwarpal.Workspaces.restore_workspace(user, workspace_id)

# Suspend/unsuspend is a platform operation (the `platform_workspaces:suspend`
# platform permission). A suspended workspace still exists, but every request
# for it is refused with Dwarpal.Workspaces.SuspendedError (a 403).
{:ok, _} = Dwarpal.Workspaces.suspend_workspace(platform_scope, workspace_id)
{:ok, _} = Dwarpal.Workspaces.unsuspend_workspace(platform_scope, workspace_id)
```

A soft-deleted workspace is removed for good once
`workspace.deleted_retention_days` (default 30, a runtime setting) have passed.
Schedule the purge yourself — there is no built-in scheduler:

```elixir
{purged, failed} = Dwarpal.Workspaces.purge_due_workspaces()
```

Purge runs the `delete_workspace_data/1` callback first, inside the same
transaction, so you can remove your own workspace-scoped rows; returning
`{:error, _}` or raising keeps the workspace for the next run.

## Your own fields on a workspace

Workspaces carry a `metadata` map (`Dwarpal.Workspaces.put_workspace_metadata/2`,
needs `settings:edit`); for anything bigger, a table of your own keyed by
`workspace_id`. See [extending users and workspaces](extending.html).

## Exporting a workspace (WS-16)

`Dwarpal.Workspaces.export_workspace/1` returns a JSON-encodable map of a
workspace's data — its profile, members, custom roles, setting overrides,
domains, enabled apps, pending invitations and plan — plus the host app's own
data under the `"app"` key:

```elixir
case Dwarpal.Workspaces.export_workspace(scope) do
  {:ok, data} -> send_download(conn, Jason.encode!(data))
  {:error, :forbidden} -> ...  # not the owner
  {:error, :disabled} -> ...   # the feature is off
end
```

Only an **owner** may export, and only while the `workspace.export_enabled`
setting is on (off by default; set `config :dwarpal, workspace: [export_enabled:
true]` or flip it at runtime with `Dwarpal.Settings`). The generated workspace
settings screen shows a **Download workspace data** button under those
conditions. To add your own data to the `"app"` key, implement the callback:

```elixir
@impl true
def export_workspace_data(workspace), do: %{"invoices" => MyApp.Invoices.export(workspace)}
```

The audit log is deliberately left out of the export. It is unbounded and has
its own tooling.

## Keeping tenant data apart

There are two layers, and you should use both.

### 1. Filters: `Dwarpal.Query`

```elixir
Invoice
|> Dwarpal.Query.scoped(scope)
|> where([i], i.status == :open)
|> Repo.all()
```

`scoped/2` adds the `workspace_id` filter and raises
`Dwarpal.MissingScopeError` when the scope has no workspace, so a missing scope
is caught in development instead of returning everyone's rows.

### 2. Row-level security: `Dwarpal.Tenant`

Postgres enforces a policy on every tenant table, so even a query that forgets
its filter sees only the current workspace.

Create the table in your own migration with the helpers in
`Dwarpal.Migration`:

```elixir
def up do
  create table(:invoices, primary_key: false) do
    add :id, :binary_id, primary_key: true
    add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
    add :number, :string, null: false
    timestamps()
  end

  # Unique per workspace, not across all of them.
  Dwarpal.Migration.tenant_unique_index(:invoices, [:number])
  Dwarpal.Migration.enable_rls(:invoices)
end
```

Run queries inside a transaction that names the workspace:

```elixir
Dwarpal.Tenant.transaction(scope, fn ->
  Repo.insert(changeset)
end)
```

The setting lasts for the transaction only (`SET LOCAL`), so a pooled
connection never carries it to another request.

> **The database role matters.** Postgres skips row-level security for
> superusers and for the role that owns a table. Run migrations as the owner
> and connect the app as a plain role. Dwarpal's migration creates that role
> (`rls: [db_role: "app_user"]`); give it a password and use it for your Repo:
>
> ```sql
> ALTER ROLE app_user WITH LOGIN PASSWORD '...';
> ```
>
> Test isolation against that role, not as the superuser. See
> [Testing](testing.md).

A unique or foreign-key violation aborts a Postgres transaction even when Ecto
turns it into a changeset error. To show the error and carry on, insert with
`mode: :savepoint`; otherwise the transaction is rolled back and
`Dwarpal.Tenant.transaction/2` returns `{:error, :rollback}`.

## Background jobs

With Oban in your dependencies, jobs run inside a workspace with the same
isolation as a request:

```elixir
defmodule MyApp.Jobs.CloseInvoices do
  use Dwarpal.Worker, queue: :default

  @impl Dwarpal.Worker
  def perform_in_workspace(scope, args, _job) do
    # scope has the workspace, no user and no permissions
    :ok
  end
end

MyApp.Jobs.CloseInvoices
|> Dwarpal.Worker.new_job(scope, %{"month" => "2026-12"})
|> Oban.insert()
```

A job acts for the workspace, not for whoever queued it. A job with no
workspace, or for a workspace that no longer exists, is cancelled.

## A workspace on its own domain

`Dwarpal.Workspaces.Resolver.Hosts` is the subdomain resolver plus each
workspace's verified domain. Use it as you would `Resolver.Subdomain`, with
`dwarpal_routes(workspace_path: "/")`, switch `custom_domains.enabled` on, and
let LiveView accept the domains:

    config :my_app, MyAppWeb.Endpoint,
      check_origin: {Dwarpal.Workspaces.CustomDomains, :allowed_origin?, []}

A verified domain routes at once, but links use it only after
`Dwarpal.Workspaces.CustomDomains.mark_live/1` has been called for it. Call that
from a plug for requests that arrive over HTTPS, so that a domain with no
certificate yet is never linked to. Two things are yours to arrange: a TLS
certificate for each domain, and signing in there, since a session cookie is not
shared between domains.
