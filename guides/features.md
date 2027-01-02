# Feature reference

One section per feature: what it does, how to turn it on, the functions and
routes you use, and what it records. Each links to the guide with the long
version. Config keys are under `config :dwarpal`; the full list, with every
default, is in `Dwarpal.Config`. Screens are the generated ones (`mix dwarpal.gen.ui`).

**Contents:**
[Sign-in](#sign-in) ·
[Accounts](#accounts) ·
[Security](#security) ·
[Tokens and APIs](#tokens-and-apis) ·
[Workspaces](#workspaces) ·
[Access control](#access-control) ·
[Platform administration](#platform-administration) ·
[Data and storage](#data-and-storage) ·
[Operations](#operations)

---

## Sign-in

### Email and password

On by default. Passwords are hashed with Argon2, at least 12 characters by
default (`sign_in: [password: [min_length: 12]]`, never below 8).

- Screens: `/users/register`, `/users/log-in`.
- Code: `Dwarpal.Accounts.register_user/1`, `get_user_by_email_and_password/2`.
- Sign-up does not reveal whether an email already has an account when
  `sign_in: [registration: [quiet: true]]` is set.
- Moving users from another system: `sign_in: [password: [legacy_hasher: Dwarpal.LegacyHasher.Bcrypt]]`
  accepts the old hashes and re-hashes them on the next sign-in
  (audit `user.password_rehashed`). `Dwarpal.Import.users/1` loads them.
- Audit: `user.signed_in`, `user.sign_in_failed`, `user.password_changed`,
  `user.password_reset`.

See [identity](identity.html).

### Magic link

A one-time sign-in link by email. On by default, valid 15 minutes
(`sign_in: [magic_link: [enabled: true, ttl_minutes: 15]]`). With `tenancy: :none`
a link also works as sign-up, with just an email.

### Google and Microsoft

```elixir
config :dwarpal, sign_in: [google: [enabled: true], microsoft: [enabled: true]]

# config/runtime.exs: secrets are read at runtime only
config :dwarpal,
  google: [client_id: System.fetch_env!("GOOGLE_ID"), client_secret: System.fetch_env!("GOOGLE_SECRET")],
  microsoft: [client_id: System.fetch_env!("MS_ID"), client_secret: System.fetch_env!("MS_SECRET")]
```

- Routes: `GET /auth/:provider` and `GET /auth/:provider/callback`.
- A provider email is trusted only when the provider says it is verified.
  For Microsoft, `sign_in: [microsoft: [trusted_tenants: [...]]]` names the
  tenants whose sign-in email is treated as verified.
- Linking and unlinking: `Dwarpal.Identities.link_identity/…`, `unlink_identity/…`,
  `can_unlink?/…` (a person cannot remove their last way in).

### Passkeys

```elixir
config :dwarpal, passkeys: [enabled: true, rp_id: "example.com", origin: "https://example.com", rp_name: "Example"]
```

- Needs HTTPS (or `localhost`). `rp_id` is your domain; `origin` is the exact site origin.
- Code: `Dwarpal.Passkeys.registration_options/1`, `register/…`, `authentication_options/…`,
  `authenticate/…`, `list/1`, `delete/…`.
- Route: `POST /users/passkey`. People add and remove passkeys on `/users/settings`.

### Enterprise SSO

OpenID Connect per workspace, with a verified email domain.

```elixir
config :dwarpal, sso: [enabled: true]
```

- Screen: `/w/:slug/sso` (owner or `settings:edit`). Routes: `POST /sso/start`, `GET /sso/callback`.
- Code: `Dwarpal.Sso.configure/…`, `for_email/1`, `enforced_for?/…`, `authorize/…`, `callback/…`.
- When SSO is enforced for a domain, those people cannot use a password.
- An SSO session opens its own workspace only, unless SSO is enforced for the person.
- Each connection says whether the provider's two-factor is trusted.
- Audit: `workspace.sso_configured`, `workspace.sso_removed`.
- `authorize_fun` and `callback_fun` replace the network calls in tests.

---

## Accounts

### Email confirmation, reset, email change

All three send a one-time link. Lifetimes: `tokens: [confirm_ttl_days: 7,
reset_password_ttl_hours: 24, change_email_ttl_days: 7]`. Confirming does not
sign the person in; they are sent to sign-in. Unconfirmed accounts can sign in
with a password and see a notice.

### Profile

`name`, `avatar_url`, `locale` and `time_zone` on the user. Locales come from
`profile: [locales: ["en-IN", "hi-IN"], default_locale: "en-IN"]`. Update with
`Dwarpal.Accounts.update_user_profile/2`. For your own fields, see
[extending users and workspaces](extending.html).

**Time zones.** The screens show times in the signed-in person's `time_zone`,
and the audit log's date filter counts days in it. Zone names are checked
against Postgres (`pg_timezone_names`). The browser does the conversion with a
hook from `phoenix-colocated/dwarpal`, so a page shows UTC until the hook runs.
In your own pages, use `Dwarpal.Web.UIComponents.local_time/1`. The workspace's
`time_zone` is stored for your app and is not used by these screens.

**Profile photo.** A person can upload a picture or give a web address. The
generated profile page opens a cropper: they pick a file, drag and zoom it inside
a square with a round preview (the avatar style), and the browser sends a
256 x 256 JPEG. `Dwarpal.Avatars.put/2` checks the size (1 MB) and the file's own
bytes (PNG, JPEG or WebP), stores it with the configured `Dwarpal.Storage`
adapter and sets `avatar_url` to `/avatars/<user id>/<random name>`, which the
generated `AvatarController` serves with a one-year cache (each upload has a new
name). Replacing or removing a picture, or deleting the account, deletes the
file. A web address is stored as it is and must start with `http://` or
`https://`. In production, point `storage` at S3 or a shared volume: the
default local folder (`priv/dwarpal_storage`, keep it out of git) is for one server.

### Metadata

A free-form map on every user and workspace for small app-owned extras.
`Dwarpal.Accounts.put_user_metadata/2`, `Dwarpal.Workspaces.put_workspace_metadata/2`.
See [extending](extending.html#the-metadata-map) and `Dwarpal.Metadata`.

### Sessions

Cookie sessions last 14 days, 60 with "remember me" (`session: [ttl_days:, remember_me_days:]`).
Each session records the device, IP and last use. People see their sessions on
`/users/sessions` and can end any of them (audit `user.session_revoked`).
`Dwarpal.Auth.disconnect_sessions/1` closes open LiveViews of ended sessions.
A "new device" email can be switched on (`email: [security_notices: [new_device: true]]`).

### Export and delete my data

`/users/settings` offers a JSON download and account deletion. Deleting signs
the person out everywhere and starts a grace window (`account: [deletion: [grace_days: 30]]`);
signing back in during it cancels. A periodic job calls
`Dwarpal.Accounts.purge_due_account_deletions/0`. Your own data joins through
`Dwarpal.Callbacks` ([extending](extending.html#5-join-the-dwarpal-lifecycle)).
Audit: `user.deletion_requested`, `user.deletion_cancelled`, `user.deleted`.

---

## Security

### Two-factor sign-in

Time-based codes (TOTP) with recovery codes.

```elixir
config :dwarpal,
  encryption_key: System.fetch_env!("DWARPAL_ENCRYPTION_KEY"),   # base64, 32 bytes
  two_factor: [enabled: true, issuer: "My App", recovery_codes: 10, remember_device_days: 30]
```

- Stays off until `encryption_key` is set. Do not rotate the key without re-encrypting stored secrets.
- Code: `Dwarpal.TwoFactor.begin_enrollment/1`, `confirm_enrollment/…`, `verify/…`,
  `disable/1`, `regenerate_recovery_codes/1`, `enabled_for?/1`.
- A code can be used once per 30-second window. Each recovery code works once.
- Route: `GET/POST /users/two-factor`. The form field is `two_factor[code]`.

### Failed-sign-in lockout

Five wrong passwords lock an account for 15 minutes
(`lockout: [max_attempts: 5, duration_minutes: 15]`). Audit `user.locked`. An
operator clears it with *Reset sign-in* in the admin console.

### Rate limits

Per IP and per email, in memory by default:

| Action | Default |
|---|---|
| `sign_in` | 5 per minute |
| `magic_link`, `reset_password` | 3 per minute |
| `invite` | 20 per hour |

Change them with `rate_limits: [sign_in: {10, :minute}]`. For several nodes use
a shared `rate_limit_store`. In tests, see [testing](testing.html).

### Captcha

`captcha: [module: MyApp.Captcha]` with a module implementing `Dwarpal.Captcha`,
for any of `:sign_in`, `:registration`, `:login_link`, `:password_reset`.

### Email wording and sending

`email: [from: {"My App", "no-reply@example.com"}, templates: MyApp.Emails, async: true]`.
`mix dwarpal.gen.ui --only emails` copies the templates for you to edit.
`email: [hook: MyApp.MailHeaders]` changes every message (headers, footers).
See the [emails guide](emails.html).

### Audit log

Security and administrative events are recorded with who, what, when and from
where (`audit: [enabled: true, store_ip: true]`; `store_ip` can be switched off
at runtime).

- Read: `Dwarpal.Audit.list/2` (workspace) and `list_platform/2`, with `:limit`,
  `:offset`, filters; `count/2`, `count_platform/2`; `export_csv/…` (capped at 10,000 rows).
- Write your own: `Dwarpal.Audit.log("invoice.sent", workspace: ws, actor: user, metadata: %{...})`.
- Prune old events from a scheduled job with `Dwarpal.Audit.prune(days)`.
- Screen: `/w/:slug/audit`, with filters, paging and export (see the import and export guide).

Events Dwarpal writes: `user.signed_in`, `user.sign_in_failed`, `user.locked`,
`user.password_changed`, `user.password_reset`, `user.email_changed`,
`user.session_revoked`, `user.deletion_requested`, `user.deletion_cancelled`,
`user.deleted`, `user.impersonation_started`, `user.impersonation_stopped`,
`api_token.created`, `api_token.revoked`, `service_token.created`,
`service_token.revoked`, `member.joined`, `member.roles_changed`,
`member.ownership_transferred`, `invitation.accepted`, `role.created`,
`role.updated`, `role.deleted`, `domain.claimed|verified|removed`,
`custom_domain.claimed|verified|removed`, `department.*`,
`department_role.*`, `department_member.*`, `member.manager_set|manager_cleared`,
`workspace.updated`,
`workspace.deleted`, `workspace.restored`, `workspace.purged`,
`workspace.sso_configured`, `workspace.sso_removed`.

### Notifications

In-app notifications with an unread bell, and an optional email per kind. Off
until you declare kinds:

```elixir
config :dwarpal,
  notifications: [
    kinds: [
      sla: [name: "SLA breach", email: true],
      security: [name: "Security", email: true, required: true]
    ],
    retention_days: 90
  ]
```

```elixir
Dwarpal.Notifications.notify(user, :sla, %{title: "Ticket 12 is overdue", path: "/tickets/12"})
Dwarpal.Notifications.notify({:members, workspace, "tickets:manage"}, :sla, fn _user ->
  %{title: gettext("A ticket is overdue")}
end)
```

- Send it inside the transaction that makes the change: a rolled-back change
  notifies nobody.
- Emails go through Oban, with retries, when it is running, and otherwise in the
  background with none.
- Screens: `/users/notifications`, `/users/settings/notifications`. The count
  updates live when `pubsub` is set.
- Maintenance deletes read notifications after `retention_days`.
- More in the [notifications guide](notifications.html).
- One workspace's inbox: `/w/:slug/notifications`.
- A link kept in `path:` breaks when a workspace changes its address. Give the
  kind a builder, `path: {MyApp.Links, :ticket, []}`, called with the
  notification and its workspace when the link is shown or emailed.

### Feature flags

Operators switch a feature on or off without a deploy, for everyone or one
workspace. (What a workspace admin switches is `Dwarpal.Apps`.)

```elixir
config :dwarpal,
  features: [quotes: [name: "Quotes", description: "Quotes and estimates", default: true]]
```

```elixir
Dwarpal.Features.enabled?(:quotes, @current_scope)

plug :require_feature, :quotes                                  # import Dwarpal.Features
on_mount {Dwarpal.Auth.LiveHooks, {:require_feature, :quotes}}  # both answer 404
```

A name or description may be `{Module, :function, args}`, to translate it when
it is shown. To send someone elsewhere with a message in place of a 404:

```elixir
live_session :quotes,
  on_mount: [{Dwarpal.Auth.LiveHooks, {:require_feature, {:quotes, redirect: "/"}}}]

plug :require_feature, {:quotes, redirect: "/", message: "Quotes are switched off."}
```

Switching for one workspace can ask for another platform permission:
`config :dwarpal, feature_workspace_permission: "platform_workspaces:manage"`.

Order: off globally means off everywhere; then the workspace's own setting; then
the global value, or the config default. Changes reach every node and open pages
over `pubsub`.

- Screen: `/admin/features`, for `platform_features:manage`.
- Audit: `feature.changed`, with the old and new values.

### Admin area

`/admin` has screens for users, workspaces, roles, runtime settings, email and
the audit log. Each needs a platform permission, and the menu shows only what
the person may open. Grant the first administrator from a console:
`Dwarpal.Platform.grant(user, "platform_admin")`.

### Announcements and site details

```elixir
config :dwarpal, site: [name: "Acme Desk", support_email: "help@example.com"]
```

A platform administrator changes these, and posts an announcement to everyone or
one workspace, from the admin area (`Dwarpal.Site`, `Dwarpal.Announcements`).

### Impersonation

A platform operator can view the app as a user to support them.

```elixir
config :dwarpal, impersonation: [enabled: true, ttl_seconds: 1800]
```

- Route: `POST /impersonate/:user_id` (admin console button). Needs `platform_users:impersonate`.
- Stop: `DELETE /impersonation`, or the banner's button. The banner is
  `<Dwarpal.Components.impersonation_banner current_scope={@current_scope} />`
  and `mix dwarpal.install` puts it at the top of `Layouts.app/1`.
- An operator cannot impersonate another operator. Both start and stop are audited with the operator as actor.

---

## Tokens and APIs

### Personal API tokens

Long-lived tokens a person creates for scripts, shown once.

```elixir
config :dwarpal, api_tokens: [enabled: true], token_signing_secret: "…base64, 32 bytes…"
```

`Dwarpal.ApiTokens.create_personal_token/…`, `list_personal_tokens/1`,
`revoke_personal_token/…`, `authenticate/1`. People manage them on
`/users/settings/api-tokens`. Accept them on an API pipeline with
`Dwarpal.Auth.fetch_api_token/2` and `require_authenticated_api/2`.

Tokens stop working while the account is suspended or waiting to be deleted, and
a password reset or sign-in reset revokes them. See
[API access](api-access.md#blocked-accounts-and-revocation).

### Access and refresh tokens

`POST /api/tokens` (email and password) returns `access_token`, `refresh_token`,
`access_expires_at`; `POST /api/tokens/refresh` exchanges a refresh token for a new
pair. Lifetimes: `tokens: [access_ttl_minutes: 15, refresh_ttl_days: 30]`.
`GET /api/me` returns the signed-in user.

### JWT access tokens

`tokens: [access_format: :jwt, jwt: [issuer:, audience:, signing_key: <RSA PEM>]]`
makes access tokens standard RS256 JWTs. `GET /api/jwks` publishes the public key
so other services verify tokens without your secret. `extra_public_keys` supports
key rotation.

### Service tokens

Machine credentials for workers and other backends, with scopes and optional expiry.

```bash
mix dwarpal.service_token create worker --scopes reports:read --expires-in-days 90
```

`Dwarpal.ServiceTokens.create_token/…`, `authenticate/1`, `revoke_token/…`;
enable with `service_tokens: [enabled: true]`. Check scopes with `Dwarpal.Auth.require_scope/2`.

See [API access](api-access.html).

---

## Workspaces

### Workspaces, personal workspaces, none

`tenancy: :none | :personal | :workspaces`. See [choosing tenancy](tenancy.html).

- Create: `/workspaces/new` or `Dwarpal.Workspaces.create_workspace/2`.
- Switch: `/workspaces`. Rename and set locale and time zone: `/w/:slug/settings`
  (`Dwarpal.Workspaces.update_workspace/2`, needs `settings:edit`).
- A renamed slug keeps working and redirects to the new one.
- Finding the workspace of a request: by slug (default), subdomain, a verified
  custom domain, or a dedicated single-tenant instance. `workspace: [resolve_by: [...]]`.
- Backfill personal workspaces for existing users: `mix dwarpal.tenancy.backfill`.

### People who do not sign in

Add someone by name, with no account to sign in to, and turn sign-in on later by
email. A member's access to one workspace can also be switched off. See
[roles and members](roles-and-members.html).

### Lifecycle

Owners soft-delete a workspace (hidden at once, restorable for
`workspace: [deleted_retention_days: 30]`); a periodic job runs
`Dwarpal.Workspaces.purge_due_workspaces/0`. Operators can suspend a workspace;
every request is then refused with a 403. Audit: `workspace.deleted`,
`workspace.restored`, `workspace.purged`.

### Members

`Dwarpal.Members.list/1`, `change_roles/…`, `remove/…`, `leave/…`,
`transfer_ownership/…`. Screen: `/w/:slug/members` with search and filter by role.
The last owner cannot leave or be removed. Open pages lose access at once when a
role changes if `pubsub:` is set.

### Invitations

`Dwarpal.Invitations.invite/…`, `resend/…`, `revoke/…`, `accept/…`,
`register_and_accept/…`, `bulk_invite/…` (CSV, up to `invitations: [max_bulk_rows: 100]`).
Links last `invitations: [ttl_days: 7]`. A person with no account registers
through the link; one with an account signs in and accepts. Screen: `/w/:slug/invitations`.

### Join by email domain

A workspace claims a company domain and proves it with a DNS TXT record. People
who sign up with a verified address of that domain can join, by the policy the
workspace sets. `domains: [enabled: true]`. Public mail providers are blocked by
`domains: [blocklist: [...]]`. Screen: `/w/:slug/domains`. See [domains](domains.html).

### Custom domains

`custom_domains: [enabled: true]`: a workspace serves on its own host
(`app.acme.com`) after verifying a TXT record. `/w/:slug/custom-domains`.
Chain `Dwarpal.Workspaces.Resolver.CustomDomain` ahead of the slug resolver.

### Trials and plan status

A workspace's plan is `trial`, `active` or `expired`.

```elixir
config :dwarpal,
  plans: [trial: {3, :month}, on_expiry: :read_only, notice_days: [14, 3, 0]]
```

- `trial:` starts a trial when a workspace is created; off by default.
- An expired plan is read-only, or with `on_expiry: :default_plan` falls back to
  the default limits.
- Guard your own writes with `plug :require_writable` (import `Dwarpal.Plans`),
  `on_mount {Dwarpal.Auth.LiveHooks, :require_writable}` or
  `Dwarpal.Plans.writable?/1`. Dwarpal's own screens (members, settings) stay
  usable, as do sign-in, export and deletion.
- Billing uses `Dwarpal.Plans.activate/2`, `start_trial/2` and `expire/1`;
  `put/2` still changes limits only.
- Operators extend, activate or end a plan at `/admin/workspaces`
  (`platform_workspaces:manage_plans`, audit `plan.changed`).
- Owners are told before the end by the daily maintenance.

### Usage counters

Counters that stop at a limit, safe under concurrent requests.

```elixir
config :dwarpal, usage: [time_zone: "Asia/Kolkata", periods: [documents: :month]]

Dwarpal.Usage.consume(scope, :documents)        # {:ok, 4} | {:error, :limit_reached}
Dwarpal.Usage.remaining(scope, :documents)      # 16
Dwarpal.Usage.refund(scope, :documents)
Dwarpal.Usage.consume(ip, :lookups, limit: 20, period: :day)
```

A workspace's limit is the plan quota of the same name. It also counts per user
or any string key, so it works with `tenancy: :none` and for visitors. Old daily
and monthly counters are removed by the daily maintenance.

### Required two-factor

A workspace can require a second factor of everyone or of chosen roles, with a
grace period, from its settings (`settings:edit`). Members without one can still
sign in, and the workspace sends them to set it up. An authenticator app, a
passkey or the workspace's own SSO counts; Google and Microsoft sign-in do not.
Note that someone with a passkey meets the rule even when they sign in with
their password.

```elixir
config :dwarpal, two_factor: [require_for_platform_roles: true]
```

Audit: `workspace.two_factor_rule_changed`.

### Confirming it is you

```elixir
config :dwarpal, reauth: [enabled: true, minutes: 15]
```

With `enabled: true` the generated screens ask again before creating tokens,
changing email, two-factor or passkeys, transferring ownership, setting up SSO,
deleting an account or workspace, and impersonating. Guard your own with
`plug :require_recent_auth, 15` (import `Dwarpal.Reauth`) or
`on_mount {Dwarpal.Auth.LiveHooks, {:require_recent_auth, 15}}`. Proof is a
password, authenticator code or passkey, else an emailed one-time link; failures
count towards the lockout.

### Refresh-token reuse

A refresh token works once. Presenting a used one again, more than 10 seconds
later, revokes every token from that sign-in, writes `api_token.reuse_detected`
and notifies the user. A quicker repeat is only refused, so a client retrying a
lost response does not sign itself out. Nothing to configure.

### Webhooks

A workspace registers addresses and events at `/w/:slug/webhooks`
(`webhooks:manage`); your app emits.

```elixir
config :dwarpal, webhooks: [events: ["invoice.sent"]]
config :my_app, Oban, queues: [webhooks: 5]

Dwarpal.Webhooks.emit(scope, "invoice.sent", %{"invoice_id" => invoice.id})
```

Needs `encryption_key` and Oban. `Dwarpal.Webhooks` documents the headers and
signature; set `header_prefix: "x-pratham"` to keep existing receivers working.
Only public `https` addresses are called, redirects are not followed, a failing
delivery is retried up to 8 times, and an endpoint that keeps failing is switched
off and its admins told.

Audit: `webhook.endpoint_created`, `webhook.endpoint_updated`,
`webhook.endpoint_deleted`, `webhook.secret_rotated`,
`webhook.endpoint_disabled`.

### Workspace API keys

Keys a workspace's own servers call your API with, managed at
`/w/:slug/api-keys` (`api_keys:manage`).

```elixir
config :dwarpal, api_keys: [scopes: ["inquiry:create"], modes: [:bearer, :signed]]

plug :require_api_key, "inquiry:create"   # import Dwarpal.ApiKeys
```

The request's scope has the key's workspace and permissions and no user. A key
holds only permissions its creator had when making it, and keeps them if the
creator later loses them. `Dwarpal.ApiKeys` documents request signing, the body
reader it needs, and `import_signed_key/2` for keys made elsewhere.

Audit: `api_key.created`, `api_key.imported`, `api_key.enabled`,
`api_key.disabled`, `api_key.deleted`.

### Apps

Switch product areas on and off per workspace:
`apps: [reports: [name: "Reports", permissions: ["report:read"], default: true]]`.
`Dwarpal.Apps.enable/…`, `disable/…`, `enabled?/…`; guard routes with
`{Dwarpal.Auth.LiveHooks, {:require_app, :reports}}`. Screen: `/w/:slug/apps`.
See [apps](apps.html).

### Plans and limits

`Dwarpal.Plans.put/…` stores a workspace's plan (seats, apps, your own quotas);
your billing system writes it, Dwarpal enforces seats and apps when inviting and
switching apps on, and you read the rest with `quota/…`. See [plans](plans.html).

---

## Access control

### Roles and permissions

Roles map to permission strings (`roles: [owner: :all, admin: [...], ...]`); a
person may hold several roles. Check with `Dwarpal.Scope.permitted?/2` or the
`:require_permission` hook; list with `Dwarpal.Permissions`. Built-ins: owner,
admin, manager, member, viewer. A person can give a role only if they hold
every permission in it, so an admin cannot hand out more than they have. See [roles and members](roles-and-members.html).

### Working in one role at a time

`role_switching: true`: someone with two or more roles picks one in the top bar
and only its permissions apply.

### Custom roles

`custom_roles: [enabled: true]` lets a workspace create its own roles from the
permissions it can grant. Screens: `/w/:slug/roles`, `/roles/new`, `/roles/:id/edit`.
`Dwarpal.Roles.create/…`, `update/…`, `delete/…`. Deleting a role removes only that
role from members. Audit: `role.created`, `role.updated`, `role.deleted`.

### Departments

Optional: switch them on with `config :dwarpal, departments: [enabled: true]` and
add their tables with `mix dwarpal.gen.migrations --departments`. It gives a
workspace a tree of departments, each with its own roles (optionally limited to a
number of people), workspace roles that its members
get automatically, and one manager per person. Reading is open to members;
changing needs `departments:manage`. Screens: `/w/:slug/departments`,
`/departments/reporting`, `/departments/new`, `/departments/:id`. The code is
`Dwarpal.Departments`, `.Roles`, `.Members` and `.Reporting`;
`mix dwarpal.gen.departments` copies it into an app that changes it. Audit:
`department.*`, `department_role.*`, `department_member.*`, `member.manager_set`,
`member.manager_cleared`. See [departments](departments.html).

### Platform roles

People who run the platform, apart from workspace roles: `platform_admin` (all)
and `support` (read-only plus impersonation). Grant and revoke in code:

```elixir
Dwarpal.Platform.grant(user, "platform_admin")
Dwarpal.Platform.revoke(user, "platform_admin")
```

Holding one gives no access to a workspace's data.

---

## Platform administration

### Admin console

For operators with a platform role.

- `/admin/users`: search, filter by status (suspended, locked), paging. *Suspend*
  and *Lift* (a suspended person cannot sign in and their sessions end), *Reset
  sign-in* (ends sessions, clears lockout), *Impersonate*.
- `/admin/workspaces`: search, filter (suspended, deleted), *Suspend* and *Lift*.
- Code: `Dwarpal.Admin.search_users/3`, `count_users/3`, `suspend_user/2`,
  `reset_sign_in/2`, `search_workspaces/3`, `count_workspaces/3` with `:limit`,
  `:offset`, `:status`.
- Non-operators get a 403. A support operator can read but not change.

---

## Data and storage

### Files

Per-workspace uploads on disk or S3-compatible storage, with size, type and
quota limits (`storage: [...]`). `Dwarpal.Files.put/…`, `put_binary/…`, `read/…`,
`url/…`, `list/…`, `delete/…`, `usage/…`; a cleanup job calls `purge_cleanups/0`.
See [files](files.html).

### Workspace export

An owner downloads the workspace's data as JSON (`workspace: [export_enabled: true]`,
also a runtime setting): members, roles, settings, domains, apps, invitations and
your data via `export_workspace_data/1`. Route: `GET /w/:slug/settings/export`.

### Isolation of your own tenant tables

Filters (`Dwarpal.Query`) and database row-level security (`Dwarpal.Tenant`,
`rls: [enabled: true, db_role: "app_user"]`) keep one tenant's rows from another.
See [workspaces](workspaces.html#keeping-tenant-data-apart).

---

## Operations

### Runtime settings

Flags and numbers an operator changes without a deploy, with config as the
default: `Dwarpal.Settings.get/…`, `put/…`, `delete/…`. Some can be overridden
per workspace. See [settings](settings.html).

```bash
mix dwarpal.settings set audit.store_ip false
```

### Background work

Daily cleanup purges due accounts and workspaces, retries file deletions, deletes
expired tokens and sessions, and prunes the audit log when
`maintenance: [audit_retention_days: n]` is set. It does not run until you
schedule it:

```elixir
# With Oban:
{Oban.Plugins.Cron, crontab: [{"@daily", Dwarpal.Maintenance.Worker}]}

# Without Oban, in your supervision tree, after the repo:
Dwarpal.Maintenance.Scheduler
```

`Dwarpal.Maintenance.run/0` returns each step's count or error. A failing step is
logged and does not stop the others. The scheduler takes a database lock, so only
one node runs it at a time. `mix dwarpal.install` adds the cron entry to an app
with Oban and no crontab, and otherwise tells you what to add.

For your own background jobs inside a workspace, see the
[background jobs guide](background-jobs.html).

### Telemetry

Dwarpal emits `:telemetry` events for sign-ins, lockouts, rate limits and more,
with no personal data in the metadata. See [events and telemetry](events.html).

### Commands

See [mix tasks](mix-tasks.html).
