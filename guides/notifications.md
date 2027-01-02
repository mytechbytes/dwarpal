# Notifications

In-app notifications with an unread count, and an optional email for each kind.
Your app decides what is worth telling someone about; Dwarpal stores it, shows
it, emails it and lets the person choose.

## Declare your kinds

Notifications are off until you declare at least one kind:

```elixir
config :dwarpal,
  pubsub: MyApp.PubSub,
  notifications: [
    kinds: [
      comment: [name: "Comments", email: false],
      sla: [name: "SLA breach", email: true],
      security: [name: "Security", email: true, required: true]
    ],
    retention_days: 90
  ]
```

| Option | Meaning |
|---|---|
| `name:` | What the person sees on their settings page |
| `email: true` | Also send it by email (needs a [mailer](emails.html)) |
| `required: true` | The person cannot switch its email off |
| `path:` | `{Module, :function, args}` that builds the link, see [links](#links) |

## Send one

```elixir
{:ok, notifications} =
  Dwarpal.Notifications.notify(user, :sla, %{
    title: "Ticket 12 is overdue",
    body: "It was due yesterday.",
    path: "/tickets/12"
  })
```

The first argument says who gets it:

| Recipients | Who |
|---|---|
| `user` | one person |
| `[user, other]` | each of them, once |
| `{:members, workspace, "tickets:manage"}` | members of the workspace who hold the permission and whose sign-in to it is not switched off |
| `{:platform, "platform_users:read"}` | people whose platform role holds the permission |

The attributes are `:title` (required), `:body`, `:path`, `:data` and
`:workspace`. With `{:members, workspace, _}` the workspace is filled in for
you. `:data` is stored as JSON, so its keys come back as strings.

A kind you have not declared raises `ArgumentError`.

`notify/3` checks no permission of the caller: decide in your own code who may
cause a notification.

### In each person's language

Pass a function instead of a map. It is called once per recipient, with the
Gettext locale set to theirs:

```elixir
Dwarpal.Notifications.notify({:members, workspace, "tickets:manage"}, :sla, fn _user ->
  %{title: gettext("A ticket is overdue"), path: "/tickets"}
end)
```

### Inside a transaction

Call `notify/3` in the transaction that makes the change it reports. If the
change rolls back, nobody is notified.

```elixir
Dwarpal.Tenant.transaction(scope, fn ->
  ticket = Repo.update!(overdue_changeset)
  Dwarpal.Notifications.notify(scope.user, :sla, %{title: "Ticket #{ticket.number} is overdue"})
end)
```

## Links

A `path:` stored with the notification breaks when a workspace changes its
address. Give the kind a builder instead, called when the link is shown or
emailed with the notification and its workspace (or `nil`):

```elixir
kinds: [ticket: [name: "Tickets", path: {MyApp.Links, :ticket, []}]]
```

```elixir
defmodule MyApp.Links do
  def ticket(notification, workspace),
    do: Dwarpal.Workspaces.path(workspace, "/tickets/#{notification.data["ticket_id"]}")
end
```

In emails a path is made into a full address with your endpoint, so set
`config :dwarpal, endpoint: MyAppWeb.Endpoint`.

## Delivery

- With Oban running, the email job is written together with the notification and
  is tried up to 8 times.
- Without Oban, emails are sent by a background task, once. A restart loses what
  had not been sent.
- If your Oban instance is not named `Oban`, set
  `notifications: [oban: MyApp.Oban]`.
- With no mailer, notifications are stored and shown but not emailed.

## Screens

`dwarpal_routes()` adds:

| Address | Shows |
|---|---|
| `/users/notifications` | the person's notifications |
| `/users/settings/notifications` | which kinds also reach them by email |
| `/w/:slug/notifications` | one workspace's notifications |

## Building your own

All of these take the person, and only ever touch that person's notifications.
Pass `scope.user`, never an id from a request.

```elixir
Dwarpal.Notifications.list(user, unread: true, limit: 20)
Dwarpal.Notifications.unread_count(user, workspace: workspace)
Dwarpal.Notifications.mark_read(user, id)        # :ok | {:error, :not_found}
Dwarpal.Notifications.mark_all_read(user)
Dwarpal.Notifications.set_email(user, :sla, false)
```

`set_email/3` returns `{:error, :required}` for a required kind and
`{:error, :no_email}` for a kind that is never emailed.

To follow changes from your own process, see
[events and telemetry](events.html).

## Cleaning up and migrating

[Maintenance](background-jobs.html) deletes read notifications older than
`retention_days` (`nil` keeps them). Unread ones are kept.

When you move from another system, `Dwarpal.Notifications.import_notification/3`
writes a notification with its own `:inserted_at` and `:read_at`, without
emailing anyone.

## Kinds Dwarpal sends itself

`plan_expiry`, `api_token_reuse` and `webhook_disabled` are built in, required,
and need no declaration.
