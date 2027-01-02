# Runtime settings

Most of Dwarpal is configured in `config :dwarpal` and validated once at boot
(`Dwarpal.Config`). Some of those choices, though, you want to change while the
app is running — turn a sign-in provider off, stop recording IP addresses,
loosen the lockout — without editing config and redeploying.

`Dwarpal.Settings` is that layer. Config files still hold the **defaults**; a
row in the `dwarpal_settings` table **overrides** one at runtime. A key with no
row reads exactly as config says, so adding the store changes nothing until you
set something.

## The rule: what lives where

Every feature follows one pattern:

1. **Secrets and setup config stay in config.** Credentials, encryption keys and
   anything that needs a migration are set in `config/runtime.exs` and read from
   the environment. They are never stored in the database and never printed.
2. **The on/off flag lives in the database.** It can be flipped at runtime and
   defaults to **off**.
3. **Missing config disables the feature.** A feature is live only when its flag
   is on *and* the config it needs is present. With the config absent it stays
   off whatever the flag says — no crash, it is simply unavailable.

So a secret like a Google client secret stays in config, while "Google sign-in
is on" is a runtime setting; and if the secret is not set, Google sign-in is off
even if the flag is on.

## The keys

Only these keys, and [your own](#your-own-settings), can be overridden.
Everything else is config-only. `mix dwarpal.settings` lists them all.

| Key | Type | Default (config) | Effect |
| --- | --- | --- | --- |
| `audit.enabled` | boolean | `audit.enabled` | Record security events at all. |
| `audit.store_ip` | boolean | `audit.store_ip` | Keep the IP on sign-in events. |
| `lockout.max_attempts` | integer | `lockout.max_attempts` | Failed passwords before a lock. |
| `lockout.duration_minutes` | integer | `lockout.duration_minutes` | How long a lock lasts. |
| `sign_in.google` | boolean | `sign_in.google.enabled` | Google sign-in, if `google.client_id`/`client_secret` are set. |
| `sign_in.microsoft` | boolean | `sign_in.microsoft.enabled` | Microsoft sign-in, if its credentials are set. |
| `email.security_notices.new_device` | boolean | `email.security_notices.new_device` | Email the user on a sign-in from a device not seen before (needs a mailer). |
| `email.security_notices.password_change` | boolean | `email.security_notices.password_change` | Email the user when their password is changed or reset (needs a mailer). |
| `custom_roles.enabled` | boolean | `custom_roles.enabled` | Workspaces may define their own roles. |

The site's details, `site.name`, `site.support_email`, `site.terms_url` and
`site.privacy_url`, are built in too, as are the social media links `social.x`,
`social.linkedin`, `social.facebook`, `social.instagram`, `social.youtube` and
`social.github`. The admin area has screens for all of these.

## Social media links

No link is shown until one is added. Set the site's on the admin area's General
screen, or as a default in config:

```elixir
config :dwarpal,
  social: [x: "https://x.com/acme", github: "https://github.com/acme"]
```

Each must be an `http` or `https` address. They appear in the footer of the
screens, the sign-in pages and the emails' HTML part. An email template that
returns its own HTML, and `config :dwarpal, email: [html: false]`, carry none.

A workspace sets its own on its settings screen. Once it has added any link, its
screens and invitation emails show only its links; until then they show the
site's. `Dwarpal.SocialLinks.get/1` returns what would be shown.

## Your own settings

```elixir
config :dwarpal,
  settings: [
    "billing.contact": [type: :string],
    "billing.note": [type: :string, max: 280],
    "help.url": [type: :url, default: "https://example.com/help"]
  ]
```

Types are `:boolean`, `:pos_integer`, `:string` and `:url` (`http` or `https`);
a string or URL is at most `max` characters, 500 by default. Read and write them
like the keys above. Store no secrets here.

## Reading a setting

Code reads through `Dwarpal.Settings`, which falls back to the config default:

```elixir
Dwarpal.Settings.get("audit.store_ip")      # the override, or the config default
Dwarpal.Settings.enabled?("sign_in.google") # flag on AND credentials present
```

`enabled?/1` is the one to use for a feature flag: it is the whole rule above in
one call. Dwarpal's own code already reads these keys this way — the audit log,
the OAuth providers and the lockout all go through the store.

## Changing a setting

### From the command line

```bash
mix dwarpal.settings
mix dwarpal.settings set audit.store_ip false
mix dwarpal.settings set lockout.max_attempts 10
mix dwarpal.settings unset audit.store_ip
```

`set` takes `true`/`false` for a boolean key and a positive integer for an
integer key; a wrong type is refused. `unset` removes the override so the key
falls back to its config default.

### From code

```elixir
{:ok, false} = Dwarpal.Settings.put("audit.store_ip", false)
{:ok, _default} = Dwarpal.Settings.delete("audit.store_ip")
```

A write is validated against the key's type and then saved. There is no sudo or
permission check in the store itself: guard the screen or task that calls it
with your own `Dwarpal.authorize!/2` or a platform permission.

## Seeing everything at once

```bash
mix dwarpal.config.check
```

prints the effective `config :dwarpal` (with secrets masked) and every runtime
key, its value, and whether that value is a database override or the config
default. `Dwarpal.Settings.describe/0` returns the same facts as data, for an
admin screen.

## How a change takes effect everywhere

Reads are served from an in-memory cache, so they cost no query on the hot path.
A write updates the cache on its node and, when `config :dwarpal, pubsub: ...` is
set, broadcasts so every other node drops its cached copy. The change then takes
effect across the cluster without a deploy. With no `pubsub` set, a single node
still updates at once; other nodes pick the change up when their cache next
reloads.

## Per-workspace overrides

Some settings make sense to vary by workspace. A key marked
`workspace?: true` in the registry can be overridden for one workspace, and the
read then resolves

    workspace override → global override → config default

so a workspace keeps the global value until it sets its own, and reverts to it
when the override is cleared. `invitations.max_bulk_rows` and the social media
links are workspace-overridable (`Dwarpal.Settings.workspace_keys/0` lists
them).

These are permission-gated user actions, not system writes: each needs
`settings:edit`, takes a `Dwarpal.Scope`, and writes to a separate,
RLS-protected `dwarpal_workspace_settings` table that never exists in an
identity-only (`:none`) app.

```elixir
Dwarpal.Settings.get("invitations.max_bulk_rows", scope)   # workspace-aware read
Dwarpal.Settings.put(scope, "invitations.max_bulk_rows", 50)    # may lower the cap, not raise it
Dwarpal.Settings.delete(scope, "invitations.max_bulk_rows")  # back to the global value
Dwarpal.Settings.describe(scope)   # each overridable key: effective value, inherited default, overridden?
```

The generated workspace settings screen surfaces these for an admin. Reading a
key without a scope — or for a workspace that has set no override — returns
exactly what `get/1` would.

## Scope and secrets

The global settings apply to the whole app, which is what an app with
`tenancy: :none` needs; per-workspace overrides (above) layer on top in a
workspace app. No secret is ever stored in `dwarpal_settings` or
`dwarpal_workspace_settings`, so neither table needs encryption; secrets stay in
config.
