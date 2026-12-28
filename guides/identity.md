# Identity and sign-in

Accounts are kept in your own database. Each product has its own accounts
(`identity: [mode: :per_product]`, the only mode in version 1).

## Sign-in methods

| Method | Config |
| --- | --- |
| Email and password | `sign_in: [password: [enabled: true, min_length: 12]]` |
| Email link ("magic link") | `sign_in: [magic_link: [enabled: true, ttl_minutes: 15]]` |
| Google | `sign_in: [google: [enabled: true]]` |
| Microsoft | `sign_in: [microsoft: [enabled: true]]` |

Passwords are hashed with Argon2. Emailed links and session tokens are stored
only as SHA-256 hashes, so a database leak does not reveal a usable token, and
every session can be revoked from the server.

### Google and Microsoft

Dwarpal uses [Assent](https://hexdocs.pm/assent) strategies. Set the client
details in `config/runtime.exs`:

```elixir
config :dwarpal,
  google: [client_id: System.fetch_env!("GOOGLE_CLIENT_ID"), client_secret: System.fetch_env!("GOOGLE_CLIENT_SECRET")],
  sign_in: [google: [enabled: true]]
```

A provider account is matched on the provider's own id, never on email:

- No account has that email: one is created. It starts verified only if the
  provider's email claim is trusted.
- An account has that email, the claim is trusted and the account's email is
  verified: the provider is linked automatically.
- Otherwise the user must sign in to the existing account first and link the
  provider from their settings. This stops someone taking over an account with
  a provider that vouches for an address it did not check.

Google's `email_verified` claim is trusted. Microsoft's `email` claim is not,
because a Microsoft account owner can set an unverified address.

If you control the Microsoft accounts that sign in, you can trust the address
for chosen tenants:

```elixir
config :dwarpal,
  sign_in: [
    microsoft: [
      enabled: true,
      trusted_tenants: [:personal, "your-tenant-id"],
      email_claim: "preferred_username"
    ]
  ]
```

`:personal` is personal Microsoft accounts; the other entries are tenant ids.
For those tenants the address counts as verified: it signs the person in to an
existing account with the same email, and a new account starts verified.
`email_claim` chooses `"email"` (the default, an optional claim) or
`"preferred_username"`, the sign-in name, which is the account's own address
for personal accounts. List only tenants whose members you trust not to
set another person's address: in a tenant you do not control, anyone who can
edit an address could take over the matching account. The default is an empty
list, which trusts nothing.

A user cannot remove their last way to sign in.

## Sessions

Signing in creates a session token kept in the Phoenix session, and optionally
in a signed "remember me" cookie (`session: [ttl_days: 14, remember_me_days: 60]`).
Signing in and out renews the session id, so an id set before sign-in cannot be
reused afterwards.

```elixir
Dwarpal.Auth.log_in_user(conn, user, %{"remember_me" => "true"})
Dwarpal.Auth.log_out_user(conn, all_devices: true)
```

A user can see their signed-in devices and manage them with
`Dwarpal.Accounts.list_user_sessions/2`, which returns each session's device,
address, when it was created (`:inserted_at`) and when it was last seen
(`:last_used_at`). `last_used_at` is refreshed as the session is used, at most
once every few minutes so a read does not write on every request.
`revoke_user_session/2` signs one device out; `revoke_other_user_sessions/2`
signs out every other device while keeping the current one. Changing a password
signs the user out everywhere else.

## Passkeys (ID-13)

Passkeys let a user sign in without a password, using their device, fingerprint
or a security key (WebAuthn / FIDO2). The private key never leaves the
authenticator; Dwarpal stores only the public key and a signature counter
(`Dwarpal.Accounts.Passkey`), so there is no secret to phish or leak. Signing in
is a challenge–response, which makes it phishing-resistant.

Turn it on with the `passkeys.enabled` setting, once `rp_id` and `origin` are
set — WebAuthn is bound to an exact relying-party id (your registrable domain)
and page origin:

```elixir
config :dwarpal,
  passkeys: [enabled: true, rp_id: "example.com", origin: "https://example.com"]
```

The generated screens cover both halves. From **Settings → Passkeys** a user
registers and removes passkeys. On the sign-in page a **Sign in with a passkey**
option lets them enter their email and authenticate; the browser signs the
challenge and a short-lived token hands the verified sign-in to the session
controller. A passkey is strong proof, so that path does not also ask for a
second factor.

The server side is `Dwarpal.Passkeys`: `registration_options/2` and `register/4`
for the registration ceremony, `authentication_options/1` and `authenticate/3`
for the authentication one, plus `list/1` and `delete/2`. Each ceremony is two
requests — keep the `Wax.Challenge` the `*_options` function returns (in the
LiveView's socket assigns) and pass it back to `register/4` or `authenticate/3`.
The browser work runs in a colocated JavaScript hook on the generated screens.

## Enterprise SSO (ID-14)

A workspace can sign its people in through its own OIDC identity provider — Okta,
Microsoft Entra ID, Google Workspace, Auth0, and the like. It builds on
[verified domains](domains.md): a workspace that has verified an email domain
(by DNS) can route everyone at that domain to its provider.

Switch the feature on with the `sso.enabled` setting, which needs an
`encryption_key` (provider client secrets are stored encrypted,
`Dwarpal.Crypto`):

```elixir
config :dwarpal,
  encryption_key: System.fetch_env!("DWARPAL_ENCRYPTION_KEY"),
  sso: [enabled: true]
```

Each workspace then configures its own connection from **SSO** on the workspace
dashboard (owners and admins, `settings:edit`): the provider's issuer /
discovery URL, a client id and secret, and three switches:

- **Enabled** turns SSO on for the workspace. Anyone whose email is at one of its
  verified domains gets a **Continue with single sign-on** option on the sign-in
  page.
- **Enforced** additionally refuses password, magic-link and social sign-in for
  those domains, so SSO becomes the only way in.
- **Trust the provider's two-factor** (on by default). Off, someone with
  two-factor on is asked for their code after the provider.

Sign-in trusts the provider's email only when its domain is a verified domain of
the connection's workspace, so a misconfigured provider cannot assert accounts it
does not own. A first-time user is created already confirmed and joins workspaces
by the usual verified-domain auto-join.

### What an SSO session may reach

A workspace admin chooses the provider, so the session it makes opens **that
workspace only**. Another workspace answers `403` until the person signs out and
signs in the normal way. Someone who belongs to more than one workspace also
cannot, from such a session, create API tokens or passkeys, change their
password, email or two-factor, link providers, or use platform permissions.

When SSO is **enforced** for the person's email domain there is no other way in,
so the session reaches everything.

### Addresses and domains

The provider's address, and every address it names, must be a public `https`
one. For a provider on your own network set `sso: [allow_private_addresses:
true]`, and only if you trust every workspace admin with that.

The daily maintenance looks up each verified domain's DNS record again. A domain
whose record has been missing for seven days stops being verified.

In your own sign-in controller, after `callback/3` succeeds, send the person to
the two-factor page when `Dwarpal.Sso.second_factor_required?/2` is true.

The server side is `Dwarpal.Sso`: `configure/2`, `get/1`, `verified_domains/1`
and `delete/1` for administration; `for_email/1` and `enforced_for?/1` for
routing and enforcement; and the browser flow `authorize/3` (build the provider
URL, stash the state) and `callback/3` (verify the return, find or create the
user). The OIDC ceremony runs through `Assent.Strategy.OIDC`; the config keys
`[:sso, :authorize_fun]` and `[:sso, :callback_fun]` override it as a test seam.

## Email verification, resets and email changes

- Registration sends a confirmation link (`tokens: [confirm_ttl_days: ...]`).
  Creating a workspace needs a verified email.
- A password reset link works once and expires
  (`tokens: [reset_password_ttl_hours: ...]`). Resetting also ends every
  session.
- Changing the email sends a link to the new address and a notice to the old
  one. The change happens only after the new address is confirmed.

Dwarpal never says whether an email has an account: requests for a link or a
reset answer the same way either way. Sign-up is the exception unless you ask
for it (below).

## Sign-up that does not reveal accounts

`Dwarpal.Accounts.sign_up/3` is the whole sign-up step: the rate limit, the
[captcha](security-and-audit.md#captcha), registering the person and sending
the email. With `sign_in: [registration: [quiet: true]]` it never says whether
the address already has an account. The answer is the same, and an address that
already has one is sent a sign-in link (or a new verification link, if its
email was never verified) and left as it was. Mistakes in what was typed still
come back as form errors. The generated registration screen uses it.

## Sign-up with just an email

`Dwarpal.Accounts.sign_up_passwordless/3` registers a person with only an email
and sends them a sign-in link, so they never choose a password. Following the
link verifies the address and signs them in; they can add a password later in
their settings. It runs the same rate limit and captcha as `sign_up/3`, needs
`sign_in: [magic_link: [enabled: true]]` (otherwise `{:error, :disabled}`), and
respects `registration: [quiet: true]`.

The generated registration screen shows an **Email me a link instead** button
for apps with `tenancy: :none` (a single app with no workspaces), where the link
is the whole sign-up. Apps with workspaces keep the password form only.

## Your own fields on a user

Users carry a `metadata` map for small app-owned extras; for anything you query
or validate, use a table of your own keyed by `user_id`. See
[extending users and workspaces](extending.html).

## Exporting and deleting a user's data

`Dwarpal.Accounts.export_user_data/1` returns a JSON-encodable map of the user's
account, linked sign-in providers and sessions. Your app's own data goes under
the `"app"` key: implement `c:Dwarpal.Callbacks.export_user_data/1` to add it.

Deletion runs on a grace window. `request_account_deletion/1` records when the
window ends (`account.deletion_grace_days`, default 30), signs the user out of
every device, and returns the revoked tokens so you can
`Dwarpal.Auth.disconnect_sessions/1`. Signing in during the window keeps the
account: `Dwarpal.Auth.create_session/3`, and so `log_in_user/3`, cancels the
deletion and says so. `cancel_account_deletion/1` does the same from your own
code. An API token request does not count as signing in; it is refused while a
deletion is pending.

`purge_due_account_deletions/0` is what actually deletes: for each account whose
window has passed it runs `c:Dwarpal.Callbacks.delete_user_data/1` and then
removes the account, cascading its sessions, identities, personal workspace and
two-factor rows. There is no built-in scheduler — call it from a periodic job
(for example an Oban cron worker, or whatever your app already uses). Each
account is purged in its own transaction, and a host callback that returns
`{:error, _}` or raises aborts that one purge and leaves the account in place,
so a transient failure is retried on the next run.

    defmodule MyApp.DwarpalCallbacks do
      @behaviour Dwarpal.Callbacks

      @impl true
      def export_user_data(user), do: %{"documents" => MyApp.Docs.export(user)}

      @impl true
      def delete_user_data(user) do
        MyApp.Docs.delete_all(user)
        :ok
      end
    end

The three settings `account.export_enabled`, `account.deletion_enabled` and
`account.deletion_grace_days` are runtime ([settings](settings.md)); the
generated settings screen offers the data download and a delete/cancel control
only while each is on.

## Bringing users from another system

Accounts with bcrypt (or other) password hashes can come across without a
password reset:

1. Set a legacy hasher: `sign_in: [password: [legacy_hasher:
   Dwarpal.LegacyHasher.Bcrypt]]` (add `{:bcrypt_elixir, "~> 3.0"}` to your
   dependencies), or write one with `Dwarpal.LegacyHasher`.
2. Copy the users in with `Dwarpal.Import.users/2` (try `dry_run: true`
   first). It keeps the hashes, links provider sign-ins, gives verified people
   a personal workspace when the app uses them, and returns the new id of
   every user so you can move the app's own tables.
3. The first time someone signs in with the old password, Dwarpal replaces the
   hash with an Argon2 one. `Dwarpal.LegacyHasher.count/0` says how many are
   left; remove the setting when it is zero.

## Protecting routes

```elixir
import Dwarpal.Auth

scope "/", MyAppWeb do
  pipe_through [:browser, :require_authenticated_user]
  live "/account", AccountLive
end
```

In LiveViews, use `Dwarpal.Auth.LiveHooks` in a `live_session`:

```elixir
live_session :signed_in,
  on_mount: [
    {Dwarpal.Auth.LiveHooks, :require_authenticated},
    {Dwarpal.Auth.LiveHooks, :set_locale}
  ] do
  live "/account", AccountLive
end
```

The hooks are `:mount_current_scope`, `:require_authenticated`,
`:redirect_if_authenticated`, `:require_workspace`, `:set_locale`,
`{:require_permission, permission}`, `{:require_app, app}` and
`{:require_platform_permission, permission}`.
