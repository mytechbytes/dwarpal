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

Other ways to find the workspace (subdomain, custom domain) are planned for a
later release. Version 1 resolves by slug.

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
