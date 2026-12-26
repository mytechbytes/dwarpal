# Tutorial: a team task list

You will add a task list that each workspace shares, where roles decide who may
add and delete. The finished app is
[`examples/team_tasks`](https://github.com/mytechbytes/dwarpal/tree/main/examples/team_tasks).

## 1. A new app with Dwarpal

```bash
mix phx.new team_tasks --binary-id
cd team_tasks
```

Add `{:dwarpal, "~> 2.3"}` and `{:igniter, "~> 0.6", only: [:dev, :test]}` to
your dependencies, then:

```bash
mix deps.get
mix dwarpal.install --tenancy workspaces --layout --home
```

`--home` replaces Phoenix's home page, so update the text that
`page_controller_test.exs` looks for.

## 2. Declare the app and its permissions

```elixir
config :dwarpal,
  apps: [
    tasks: [
      name: "Tasks",
      permissions: ["task:read", "task:write", "task:delete"],
      default: true
    ]
  ],
  roles: [
    owner: :all,
    admin: [
      "members:manage", "apps:manage", "settings:edit", "roles:manage",
      "webhooks:manage", "api_keys:manage",
      "task:read", "task:write", "task:delete"
    ],
    manager: ["task:read", "task:write", "task:delete"],
    member: ["task:read", "task:write"],
    viewer: ["task:read"]
  ]
```

Setting `roles` replaces the defaults, so keep Dwarpal's own permissions on
`admin`.

## 3. The table

```elixir
def change do
  create table(:tasks, primary_key: false) do
    add :id, :binary_id, primary_key: true
    add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
    add :title, :string, null: false
    add :done, :boolean, null: false, default: false

    timestamps(type: :utc_datetime_usec)
  end

  create index(:tasks, [:workspace_id, :inserted_at])
  Dwarpal.Migration.enable_rls(:tasks)
end
```

## 4. The context

Every function takes the scope, checks the permission, filters by the workspace
and runs inside `Dwarpal.Tenant.transaction/2`.

```elixir
def list_tasks(scope) do
  Dwarpal.authorize!(scope, "task:read")

  {:ok, tasks} =
    Dwarpal.Tenant.transaction(scope, fn ->
      Task |> Dwarpal.Query.scoped(scope) |> Repo.all()
    end)

  tasks
end

def create_task(scope, attrs) do
  Dwarpal.authorize!(scope, "task:write")
  workspace_id = Dwarpal.Query.workspace_id!(scope)

  {:ok, result} =
    Dwarpal.Tenant.transaction(scope, fn ->
      %Task{workspace_id: workspace_id} |> Task.changeset(attrs) |> Repo.insert()
    end)

  result
end
```

Never take `workspace_id` from a form or URL parameter: take it from the scope.

## 5. The route and the page

```elixir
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
```

In the LiveView, guard the page and hide what the person may not do:

```elixir
on_mount {Dwarpal.Auth.LiveHooks, {:require_app, :tasks}}
on_mount {Dwarpal.Auth.LiveHooks, {:require_permission, "task:read"}}
```

```heex
<.button :if={Dwarpal.can?(@current_scope, "task:delete")} phx-click="delete">
  Delete
</.button>
```

Hiding a button is not the check. `authorize!` in the context is.

## 6. Test that workspaces stay apart

```elixir
test "another workspace cannot see it", %{scope: scope} do
  {:ok, _} = Tasks.create_task(scope, %{title: "Ours"})

  other = Dwarpal.TestHelpers.confirmed_user_fixture()
  workspace = Dwarpal.TestHelpers.workspace_fixture(other, %{slug: "other-team"})
  theirs = Dwarpal.TestHelpers.workspace_scope(other, workspace)

  assert Tasks.list_tasks(theirs) == []
end
```

This proves the query filter. To prove row-level security too, see
[Testing](testing.md): Postgres skips it for superusers.
