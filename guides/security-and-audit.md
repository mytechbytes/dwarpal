# Security and audit

## Rate limits

Limits count per IP address and per email (or user, or workspace) in a fixed
window. Both dimensions are tracked, so one address trying many accounts and
many addresses trying one account are both held back.

| Action | Default | Applied in |
| --- | --- | --- |
| `sign_in` | 5 a minute | `Dwarpal.Accounts.authenticate/3` |
| `magic_link` | 3 a minute | `Dwarpal.Accounts.request_login_link/3` |
| `reset_password` | 3 a minute | `Dwarpal.Accounts.request_password_reset/3` |
| `invite` | 20 an hour | `Dwarpal.Invitations.invite/4` and `resend/3` |

```elixir
config :dwarpal, rate_limits: [sign_in: {10, :minute}, invite: {50, :hour}]
```

Check your own actions with `Dwarpal.RateLimit.check/2`:

```elixir
case Dwarpal.RateLimit.check(:export, user: user.id, ip: ip) do
  :ok -> export()
  {:error, {:rate_limited, seconds}} -> "Try again in #{seconds} seconds"
end
```

Counters live in memory on each node (`Dwarpal.RateLimit.ETS`). On several
nodes, each node counts on its own, so the effective limit is higher. For a
shared count, implement `Dwarpal.RateLimit.Store` with Redis or the database and
set `rate_limit_store: MyApp.SharedStore`.

**The client address.** Dwarpal reads the connection's `remote_ip`. Behind a
proxy or load balancer that is the proxy, so every visitor shares one rate limit
and one address in the audit log. `Dwarpal.Plug.ClientIP` sets it to the
visitor's, from headers that only your proxies are believed about:

```elixir
# In the endpoint, after `use Phoenix.Endpoint`.
def call(conn, opts) do
  client_ip = Dwarpal.Plug.ClientIP.init(trusted: [:private])
  conn |> Dwarpal.Plug.ClientIP.call(client_ip) |> super(opts)
end
```

Behind Cloudflare, use `trusted: [:private, :cloudflare], header:
"cf-connecting-ip"`. Pass the address to the functions that take `ip:` with
`Dwarpal.Auth.client_ip/1`, which takes a `conn` or, while mounting, a LiveView
socket. For sockets, add `:peer_data` and `:x_headers` to their `connect_info`.
`mix dwarpal.install` leaves the lines in your endpoint, commented out. Without
them, Dwarpal logs one warning when a private address sends `x-forwarded-for`.

## Captcha

Dwarpal can ask for a check that a person is there (Cloudflare Turnstile,
hCaptcha, ...) on sign-in, sign-up, sign-in links and password resets. It does
not draw the widget: add the service's script and widget to the generated
forms, and write a module that verifies the answer:

```elixir
defmodule MyApp.Turnstile do
  @behaviour Dwarpal.Captcha

  @impl true
  def verify(token, %{ip: ip}), do: MyApp.Turnstile.siteverify(token, ip)

  # Optional: ask only after failures from this address. Decide from `ip` and
  # `email`, never from whether `user` exists.
  @impl true
  def required?(%{action: :sign_in, ip: ip}), do: MyApp.Failures.recent?(ip)
  def required?(_context), do: true
end

config :dwarpal, captcha: [module: MyApp.Turnstile, param: "cf-turnstile-response"]
```

The generated screens read the answer from the request parameter named by
`:param` and pass it as `captcha:`. A request that needs the check and fails
gets `{:error, :captcha}` before any password is checked, so it does not count
as a wrong password. The rate limit is checked first. Keep `required?/1` from
treating known and unknown addresses differently, or it reveals which have
accounts: a rule such as "the account has failed twice" asks for the check only
for addresses that exist. Dwarpal does not keep a failure count for addresses
that have no account, so count failures yourself, by IP address or by the
address typed, and call that from `required?/1`.

Dwarpal looks for `required?/1` after loading your module, so it is found even
in dev and tests, where modules load on first use.

## Sending email in the background

`request_login_link/3`, `request_password_reset/3` and `sign_up/3` answer the
same for every address, but sending takes as long as your mail server, and only
an address with an account gets a message. A visitor who times the answer can
tell which addresses have accounts. Set `config :dwarpal, email: [async:
true]` (or pass `async: true` to a call) and the token and the email are made in
a background task under `Dwarpal.TaskSupervisor`, so every address is answered
at once. A failed send is logged, not shown. In tests, call
`Dwarpal.Accounts.await_deliveries/1` before looking at the mailbox.

## Headers and wrapping on every email

`config :dwarpal, email: [hook: MyApp.MailHeaders]` names a module with
`prepare(email, kind, assigns)` (`Dwarpal.Email.Hook`) that is called with each
`Swoosh.Email` just before it is delivered: add `Auto-Submitted`, a
`Reply-To`, or wrap the body.

## Failed sign-in lockout

After `lockout: [max_attempts: 5]` wrong passwords, password sign-in for that
account is paused for `duration_minutes: 15` and the user gets an email. The
lock is stored on the account.

Only password sign-in is paused. An email link or Google/Microsoft sign-in still
works, and a password reset lifts the lock, so an attacker cannot lock the
real owner out entirely. Show the same message ("Invalid email or password") for
a wrong password, an unknown email and a locked account, so the page does not
reveal which.

The same limit and lockout apply to `POST /api/tokens`. A suspension, a sign-in
reset and a password change or reset also reach API tokens: see
[API access](api-access.md#blocked-accounts-and-revocation).

## Two-factor sign-in

Two-factor adds an authenticator-app code (TOTP) and one-time recovery codes on
top of the password (ID-12). It is **off until you set `encryption_key`**, which
encrypts each account's TOTP secret at rest:

```elixir
# generate once, keep it in a secret (not in source)
:crypto.strong_rand_bytes(32) |> Base.encode64()

config :dwarpal,
  encryption_key: System.get_env("DWARPAL_ENCRYPTION_KEY"),
  two_factor: [enabled: true, issuer: "My App"]
```

`two_factor.enabled` is also a runtime setting (`Dwarpal.Settings`), so you can
switch it on or off without a deploy, but it stays off while `encryption_key` is
unset. `Dwarpal.TwoFactor` is the API: `begin_enrollment/1` and
`confirm_enrollment/2` turn it on for a user (returning the recovery codes once),
`verify/2` checks a code or an unused recovery code on sign-in, and `disable/1`
turns it off. Recovery codes are stored only as Argon2 hashes and each works
once; `regenerate_recovery_codes/1` issues a fresh set.

An authenticator code works once. After `lockout.max_attempts` wrong codes in a
row no code is accepted for `lockout.duration_minutes`, the waiting sign-in is
dropped and `user.two_factor_locked` is written to the audit log
(`Dwarpal.TwoFactor.locked?/1`).

A sign-in flow checks `Dwarpal.Auth.two_factor_required?/1` after the password.
When true it calls `start_two_factor/3` (which records the half-finished sign-in
in the session without creating a session token) and sends the user to the
challenge page; once `Dwarpal.TwoFactor.verify/2` passes, `complete_two_factor/1`
finishes signing them in. The generated screens wire this up for all three
sign-in methods — password, magic link and OAuth.

The challenge page offers "remember this device": `Dwarpal.Auth.trust_device/2`
sets a signed cookie so later sign-ins on that browser skip the code for
`two_factor.remember_device_days` (default 30; `0` turns the choice off). The
sign-in flow checks `two_factor_required?/2` (the two-argument form, which also
reads the cookie) instead of `/1`. A new password or a new two-factor setup
forgets every remembered device. The cookie only skips the *second* factor —
the first is still required — so a stolen cookie alone cannot sign in.

## Security emails

Dwarpal can email a user about two sensitive events (SE-04). Both are **off by
default** and are runtime settings (see the [settings guide](settings.md)), so
turn them on when you want them, without a deploy:

```elixir
# in config as the default, or at runtime with mix dwarpal.settings / Dwarpal.Settings.put
config :dwarpal, email: [security_notices: [new_device: true, password_change: true]]
```

- **New-device sign-in** (`email.security_notices.new_device`) — sent when a
  user signs in from a device whose browser user agent has not been seen on one
  of their sessions before. The email names the device and IP when known. The
  very first sign-in counts as a new device; a sign-in with no user agent does
  not trigger it.
- **Password changed** (`email.security_notices.password_change`) — sent when a
  password is changed from settings or reset through a reset link.

The wording is the `:new_device` and `:password_changed` templates in
`Dwarpal.Email.Templates`, in the recipient's language. A notice needs a mailer,
so with none configured it stays off even when switched on.

## Audit log

Security events are recorded in `dwarpal_audit_events` with who did it, what,
when and (optionally) the IP address.

| Action | When |
| --- | --- |
| `user.signed_in`, `user.sign_in_failed`, `user.locked` | sign-in |
| `user.password_changed`, `user.password_reset`, `user.email_changed` | account changes |
| `user.session_revoked` | the user signed out one of their devices |
| `workspace.updated` | settings changed (field names, not values) |
| `member.roles_changed`, `member.removed`, `member.left` | membership |
| `invitation.sent`, `.resent`, `.revoked`, `.accepted` | invitations |
| `app.enabled`, `app.disabled` | apps |
| `department.*`, `department_role.*`, `department_member.*`, `member.manager_set`, `member.manager_cleared` | departments (see [departments](departments.md)) |

Workspace events carry the workspace id and sit under row-level security like
any workspace data. Account events have no workspace and are read only by
Dwarpal's own system context. Passwords, tokens and links are never recorded,
and an email is kept only for a failed sign-in on an unknown account, when it
looks like an address.

```elixir
Dwarpal.Audit.log("invoice.exported",
  workspace: scope.workspace,
  actor: scope.user,
  metadata: %{"count" => 12}
)
Dwarpal.Audit.list(scope, limit: 50, action: "member.removed")   # needs "audit:read"
Dwarpal.Audit.prune(365)               # delete events older than 365 days
```

`list/2` takes `:action`, `:actor` (a user id), and `:since` / `:until`
(`DateTime`s, inclusive), and preloads each event's actor so you can show who
did it. A platform administrator reads every event, including account events
that have no workspace, with `Dwarpal.Audit.list_platform/2`. It needs the
platform permission `platform_audit:read`, which `platform_admin` holds.

### Workspace audit viewer (AU-02)

The generated UI ships a per-workspace audit viewer at `/w/:slug/audit`, guarded
by `audit:read`. It lists the newest events, filters by action, actor and a date
range, and with `audit:export` downloads the filtered log as Excel, CSV, PDF or
text (see [Import and export](import-export.md)). `GET /w/:slug/audit/export.csv`
(an `AuditController` download) still works and needs both permissions. Its CSV comes from
`Dwarpal.Audit.export_csv/2`, which takes the same options as `list/2`:

```elixir
Dwarpal.Audit.export_csv(scope, action: "member.removed", since: ~U[2026-01-01 00:00:00Z])
```

Events are kept until you remove them: schedule `Dwarpal.Audit.prune/1`. Turn
the log off with `audit: [enabled: false]`, or keep sign-in events without the
address with `audit: [store_ip: false]`.

## Impersonation (AD-03)

For support, a platform operator can view the app as another user. The operator
stays signed in as themselves; the impersonation is an overlay on their session,
so leaving it restores them at once and there is no server-side state to keep in
step across nodes. While it is active `current_scope.user` is the person being
viewed and `current_scope.impersonator` is the operator
(`Dwarpal.Scope.impersonating?/1`), so every permission check runs as that
person — the operator sees exactly what they see.

While viewing as someone, anything that changes how they sign in is refused:
password, email, two-factor, passkeys, API tokens, linked providers and account
deletion.

It is off until the `impersonation.enabled` setting turns it on (config or
`Dwarpal.Settings`), and starting one needs the platform permission
`platform_users:impersonate`, which `platform_admin` holds and which the default
`support` role is also given. An operator cannot impersonate themselves or
another platform operator, so support cannot borrow admin powers. Each one is
time-limited (`impersonation.ttl_seconds`, 30 minutes by default); once it lapses
the operator is simply themselves again.

    config :dwarpal,
      impersonation: [enabled: true, ttl_seconds: 1800]

The generated `ImpersonationController` and its routes drive it:

    # start, from your platform admin tooling (guard this route yourself too)
    POST /impersonate/:user_id
    # leave, from the banner
    DELETE /impersonation

and the plug helpers `Dwarpal.Auth.impersonate/2` and
`Dwarpal.Auth.stop_impersonating/1` do the work. Both are written to the audit
log (`user.impersonation_started`, `user.impersonation_stopped`) with the
operator as the actor. So the operator always knows, put the banner at the top of
your app layout — `mix dwarpal.install` adds this line:

    <Dwarpal.Components.impersonation_banner current_scope={@current_scope} />

It shows whose view is on screen and a **Stop impersonating** button, and renders
nothing when no impersonation is active.

## Telemetry

Attach with `:telemetry.attach/4`, or turn the events into metrics with
`Telemetry.Metrics`:

| Event | Measurements | Metadata |
| --- | --- | --- |
| `[:dwarpal, :sign_in, :success]` | `count` | `user_id`, `ip` |
| `[:dwarpal, :sign_in, :failure]` | `count` | `reason`, `user_id`, `ip` |
| `[:dwarpal, :account, :locked]` | `count` | `user_id`, `ip` |
| `[:dwarpal, :permission, :denied]` | `count` | `permission`, `user_id`, `workspace_id` |
| `[:dwarpal, :tenant, :resolved]` | `duration` | `result`, `workspace_id` |
| `[:dwarpal, :rate_limit, :exceeded]` | `count` | `action`, `dimension` |

Metadata never holds an email address or a password. A burst of
`:permission, :denied` or `:sign_in, :failure` events is worth an alert.

## What else Dwarpal does for you

- Sessions are stored hashed and can be revoked from the server; signing in and
  out renews the session id.
- Changing or resetting a password ends the user's other sessions.
- Emailed links work once and expire.
- Postgres row-level security backs every query filter.
- An unknown workspace and a workspace you do not belong to look the same (404).

## Changing the encryption key

Two-factor secrets, single sign-on client secrets, webhook secrets and signed
API key secrets are encrypted with `encryption_key`. To change it without
locking anyone out:

1. Set the new key and keep the old one for reading, then deploy:

   ```elixir
   config :dwarpal,
     encryption_key: System.fetch_env!("DWARPAL_ENCRYPTION_KEY"),
     previous_encryption_keys: [System.fetch_env!("DWARPAL_OLD_ENCRYPTION_KEY")]
   ```

2. `mix dwarpal.encryption.rotate --dry-run`, then without `--dry-run`. In a
   release, call `Dwarpal.Crypto.Rotation.run()`.
3. When nothing is left under it, remove the old key.

## Sign-in token lifetimes

`tokens: [two_factor_ttl_seconds: 600]` is how long a person has to enter their
code; `passkey_login_ttl_seconds: 60` is how long the token between the passkey
check and the sign-in request is valid.
