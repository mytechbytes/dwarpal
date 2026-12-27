# Plan limits

Dwarpal stores a workspace's plan limits and enforces the two it owns —
**seats** and **apps** — but it **does not bill**. Your billing system writes
the limits; Dwarpal reads them. See `Dwarpal.Plans`.

## What a plan holds

| Field | Meaning | Enforced by |
| --- | --- | --- |
| `name` | A label billing sets (e.g. `"pro"`), for display and your own logic | — |
| `seats` | The most members a workspace may have | **Dwarpal** |
| `apps` | The app ids that may be switched on | **Dwarpal** |
| `quotas` | Host-defined counters (e.g. documents) | **you** |

A limit of `nil` means unlimited (and, for `apps`, all apps allowed).

## Trials, the banner and switching plans off

`Dwarpal.Components.plan_status_banner/1` shows the days left on a trial, or
that the workspace is read-only. Its `:trial`, `:read_only` and `:action` slots
take your wording and a "contact us" link:

```heex
<Dwarpal.Components.plan_status_banner workspace={@current_scope.workspace}>
  <:action><.link href="mailto:sales@example.com">Contact us</.link></:action>
</Dwarpal.Components.plan_status_banner>
```

The generated layout already shows it, and its `:banner` slot replaces it on a
page with a message of your own.

```elixir
config :dwarpal,
  plans: [
    max_extension_days: 90, # the most an operator adds at once; default 3650
    enabled: false          # no trials, banner or operator controls
  ]
```

## Billing writes, Dwarpal reads

Call `Dwarpal.Plans.put/2` from your billing webhook. It is a system write, not
a permission-gated user action, and it replaces the whole plan — a limit left
out becomes unlimited:

```elixir
Dwarpal.Plans.put(workspace,
  plan: "pro",
  seats: 25,
  apps: ["invoices", "reports"],
  quotas: %{"documents" => 10_000}
)

Dwarpal.Plans.get(workspace)
#=> %{name: "pro", seats: 25, apps: ["invoices", "reports"], quotas: %{"documents" => 10_000}}

Dwarpal.Plans.clear(workspace)   # revert to the configured default
```

A workspace with no plan row uses the configured default, unlimited unless you
set one — so a self-hoster without billing is unlimited and nothing breaks
before billing is wired up:

```elixir
config :dwarpal,
  plans: [
    default_name: "free",
    default_seats: 5,            # omit for unlimited
    default_apps: ["invoices"]   # omit to allow all apps
  ]
```

## Seats

A seat is taken by each current member **and** each open (pending, unexpired)
invitation, so a burst of invites cannot overshoot. Dwarpal enforces this inside
`Dwarpal.Invitations`: sending an invitation that would exceed the cap is
refused with `{:error, :seat_limit}`; re-inviting someone who already has an open
invitation reuses their seat; a revoked or expired invitation frees it.
Accepting an invitation never fails on seats — the seat was reserved when the
invitation was sent.

For display, `Dwarpal.Plans.seat_usage(scope)` returns `{used, limit}`.

## Apps

`Dwarpal.Apps.enable/2` refuses an app not in the plan's `apps` list with
`{:error, :app_not_in_plan}`.

## Downgrades are soft

A downgrade can leave a workspace over a new, lower limit. Dwarpal never removes
members or disables apps to fit: it refuses *new* adds and refuses switching on
*more* apps; what is already there keeps working. Disabling an over-limit app is
always allowed.

## Usage quotas are yours

Dwarpal stores quota numbers but does not count usage. Read a quota with
`Dwarpal.Plans.quota(scope, :documents)` (it returns the number or `nil` for
unlimited) and enforce it where you create the thing it limits.
