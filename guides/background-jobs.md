# Background jobs

Two things run outside a request: Dwarpal's daily cleanup, which you must
schedule, and your own jobs that work inside a workspace.

## Schedule the daily cleanup

It does not run until you schedule it, in one of two ways.

With Oban, add the worker to the cron plugin:

```elixir
config :my_app, Oban,
  plugins: [
    {Oban.Plugins.Cron, crontab: [{"@daily", Dwarpal.Maintenance.Worker}]}
  ]
```

`mix dwarpal.install` adds this entry to an app with Oban and no crontab, and
otherwise tells you what to add.

Without Oban, add the scheduler to your supervision tree, after the repo:

```elixir
children = [MyApp.Repo, Dwarpal.Maintenance.Scheduler]
```

It runs a minute after start and then once a day. A database lock lets only one
node run it at a time. `:initial_delay` and `:interval`, in milliseconds, change
the timing: `{Dwarpal.Maintenance.Scheduler, interval: :timer.hours(12)}`.

## What it does

| Step | What | Runs when |
|---|---|---|
| `accounts` | purges accounts whose grace period has passed | always |
| `workspaces` | purges deleted workspaces the same way | workspaces are used |
| `plan_notices` | sends plan expiry notices | workspaces are used |
| `files` | retries deleting stored objects that failed | workspaces are used |
| `domain_checks` | checks verified domains still hold their DNS record | domains or SSO are on |
| `audit_log` | deletes old audit events | `maintenance: [audit_retention_days: n]` is set |
| `api_tokens`, `service_tokens` | deletes expired tokens | always |
| `sessions` | deletes expired sessions and emailed links | always |
| `usage` | prunes usage counters | always |
| `webhooks` | prunes old deliveries | webhooks are on |
| `notifications` | deletes old read notifications | notifications are on and `retention_days` is set |

## Run it by hand

```elixir
Dwarpal.Maintenance.run()
#=> %{accounts: {:ok, %{purged: 0, failed: 0}}, api_tokens: {:ok, 3}, ...}
```

Each step returns `{:ok, result}` or `{:error, message}`. A failing step is
logged and does not stop the others. The Oban job succeeds even then, and the
next day tries again, so watch your logs for `Dwarpal maintenance:`.

`Dwarpal.Maintenance.Scheduler.run_locked/0` does the same under the lock, and
returns `:locked` when another node is already running it.

## Your own jobs inside a workspace

A job has no request, so nothing has set the workspace for it. `Dwarpal.Worker`
does that for an Oban job. Add `:oban` to your app's dependencies, then:

```elixir
defmodule MyApp.Jobs.CloseInvoices do
  use Dwarpal.Worker, queue: :default

  @impl Dwarpal.Worker
  def perform_in_workspace(scope, %{"month" => month}, _job) do
    MyApp.Billing.close_month(scope, month)
    :ok
  end
end
```

```elixir
MyApp.Jobs.CloseInvoices
|> Dwarpal.Worker.new_job(scope, %{"month" => "2027-01"})
|> Oban.insert()
```

- `new_job/4` takes a scope or a workspace id, and puts the id in the job's args.
  Args arrive with string keys.
- The job loads the workspace and runs `perform_in_workspace/3` inside
  `Dwarpal.Tenant.transaction/2`, so row-level security applies as it does for a
  request.
- Returning `{:error, _}` or `{:cancel, _}` rolls back its database changes.
- A job whose workspace no longer exists is cancelled, not retried.
- The scope has the workspace but **no user and no permissions**. A job acts for
  the workspace, not for whoever queued it, so check permissions before you queue
  it.

Because the work is inside one database transaction, keep slow calls to other
services out of it.
