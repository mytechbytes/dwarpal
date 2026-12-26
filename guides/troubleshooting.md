# Troubleshooting

### The app will not start and names a `:dwarpal` key

The configuration is checked at boot. The message says which key is wrong.
`Dwarpal.Config` lists every option.

### One workspace can read another's rows

Postgres skips row-level security for superusers and for the owner of a table.
Connect the app as a plain role (see [Workspaces](workspaces.md)), and filter
with `Dwarpal.Query.scoped/2`.

### `Dwarpal.MissingScopeError`

A query ran with a scope that has no workspace. Behind a workspace route, check
that the pipeline has `:fetch_current_workspace` and the `live_session` has
`{Dwarpal.Auth.LiveHooks, :require_workspace}`.

### The screens have the wrong colours

Phoenix's daisyUI theme is overriding Dwarpal's. In `assets/css/app.css`, remove
the daisyUI `@plugin` blocks and add `@import "./theme.css";` after the Tailwind
import. `mix dwarpal.install` does this.

### `page_controller_test.exs` fails after installing

`--home` replaced the home page. Change the text the test looks for.

### Webhooks stay "pending"

With `oban: false` nothing is sent on its own. Otherwise check that Oban is
running and has a `webhooks` queue.

### A signed API request is refused

- `stale`: the sender's clock is more than five minutes off.
- `unauthorized`: sign the exact bytes sent, and check that the endpoint sets
  `body_reader: {Dwarpal.ApiKeys, :read_body, []}`.
