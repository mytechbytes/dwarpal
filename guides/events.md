# Events and telemetry

Dwarpal tells your app about things in two ways: **PubSub messages**, so open
pages can react, and **telemetry events**, for metrics and alerts. To tell
another system over HTTP, use [webhooks](webhooks.html); for a lasting record,
the [audit log](security-and-audit.html#audit-log).

## PubSub messages

Name your PubSub server. Without it nothing is sent, and a change is picked up on
the next request or reconnect.

```elixir
config :dwarpal, pubsub: MyApp.PubSub
```

| Message | Sent when | Subscribe with |
|---|---|---|
| `{:dwarpal, :membership_changed, %{workspace_id: _, user_id: _, change: change}}` | a member's roles change, or they leave, are removed or are switched off (`:roles`, `:left`, `:removed`, `:disabled`) | `Dwarpal.Events.subscribe(workspace_id)` |
| `{:dwarpal, :roles_changed, %{workspace_id: _}}` | a custom role is created, changed or deleted | `Dwarpal.Events.subscribe(workspace_id)` |
| `{:dwarpal, :apps_changed, %{workspace_id: _, app: _, enabled: _}}` | an app is switched on or off | `Dwarpal.Events.subscribe(workspace_id)` |
| `{:dwarpal, :notifications_changed, %{user_id: _}}` | someone's notifications are added or read | `Dwarpal.Notifications.subscribe(user_id)` |
| `{:dwarpal, :impersonation_stopped, %{session: _}}` | an operator stops viewing as someone else; `session` is the live socket id of the session they stopped in | `Dwarpal.Events.subscribe_operator(operator_id)` |
| `{:dwarpal, :platform_roles_changed, %{user_id: _}}` | a platform role is granted to or revoked from someone | `Dwarpal.Events.subscribe_operator(user_id)` |

Subscribing checks no permission. Take the ids from the current scope, never from
a request.

### In your LiveViews

A LiveView that mounts with `{Dwarpal.Auth.LiveHooks, :require_workspace}` is
already subscribed to its workspace, so do not subscribe again. Dwarpal handles
these for you:

- a change to **your own** membership reloads your permissions, or sends you away
  if you lost access;
- a custom role created, changed or deleted reloads your permissions too, and
  sends you away if the page is no longer open to you;
- an app switched on or off reloads the scope;
- a change in notifications updates the unread count (with the `:set_locale`
  hook);
- on a page where an operator is viewing as someone else, the view ends when
  they stop it in another tab, lose the permission, or impersonation is turned
  off.

Other messages on those topics reach your view: other people's membership
changes, and notification changes. So **a LiveView that
defines `handle_info/2` needs a catch-all clause**:

```elixir
def handle_info({:dwarpal, :membership_changed, _}, socket),
  do: {:noreply, assign(socket, :members, load_members(socket.assigns.current_scope))}

def handle_info(_message, socket), do: {:noreply, socket}
```

## Telemetry

| Event | Measurements | Metadata |
|---|---|---|
| `[:dwarpal, :sign_in, :success]` | `count` | `user_id`, `ip` |
| `[:dwarpal, :sign_in, :failure]` | `count` | `reason`, `user_id`, `ip` |
| `[:dwarpal, :account, :locked]` | `count` | `user_id`, `ip` |
| `[:dwarpal, :permission, :denied]` | `count` | `permission`, `user_id`, `workspace_id` |
| `[:dwarpal, :tenant, :resolved]` | `duration` (native units) | `result`, `workspace_id` |
| `[:dwarpal, :rate_limit, :exceeded]` | `count` | `action`, `dimension` |

Metadata never holds an email address or a password. It does hold user ids and IP
addresses, so treat what you store as personal data.

Attach a handler once, when your app starts:

```elixir
:telemetry.attach_many(
  "my-app-dwarpal",
  [[:dwarpal, :account, :locked], [:dwarpal, :permission, :denied]],
  &MyApp.SecurityAlerts.handle_event/4,
  nil
)
```

```elixir
defmodule MyApp.SecurityAlerts do
  require Logger

  def handle_event(event, _measurements, metadata, _config) do
    Logger.warning("#{Enum.join(event, ".")} #{inspect(metadata)}")
  end
end
```

A handler runs in the process that emitted the event, so hand slow work to
another process.

Or turn them into metrics with `Telemetry.Metrics`:

```elixir
counter("dwarpal.sign_in.failure.count", tags: [:reason])
counter("dwarpal.rate_limit.exceeded.count", tags: [:action])
distribution("dwarpal.tenant.resolved.duration", unit: {:native, :millisecond})
```
