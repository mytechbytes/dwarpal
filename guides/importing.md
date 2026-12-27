# Importing from your own code

For an app that had its own trials, notifications or feature switches before
using Dwarpal's. Run these once, from a release task or a script, after the
Dwarpal migrations. None checks a permission, so call them from nowhere a
person can reach.

## Trials

```elixir
for sub <- MyApp.Repo.all(MyApp.Subscription) do
  case sub.status do
    "active" -> Dwarpal.Plans.activate(sub.workspace_id)
    "trial" -> Dwarpal.Plans.start_trial(sub.workspace_id, sub.trial_ends_at)
  end
end
```

A trial that already ended keeps its date, so the workspace stays read-only. A
workspace with no row is not limited. To stop Dwarpal emailing owners before a
trial ends, set `plans: [notice_days: []]`.

## Notifications

Declare the kinds first, then:

```elixir
Dwarpal.Notifications.import_notification(user, :sla, %{
  title: old.title,
  body: old.body,
  path: old.path,
  workspace: old.workspace_id,
  inserted_at: old.inserted_at,
  read_at: old.read_at
})
```

Nobody is emailed. Running it twice makes two copies. The times are
`DateTime`s.

## Feature switches

Declare the flags under `config :dwarpal, features:`, then:

```elixir
Dwarpal.Features.import_switch(:quotes, false)
Dwarpal.Features.import_switch(:api, false, workspace: workspace_id)
```

Importing again replaces the value.

Drop the old tables once you have checked the result.
