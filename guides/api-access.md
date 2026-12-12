# API access and tokens

Dwarpal lets non-browser clients — a mobile app, a worker, a script — sign in
with tokens instead of a session cookie (AT-02, TK-01). It is off until you set
a signing secret and turn it on.

## Turning it on

Set a signing secret (base64 of 32 random bytes) and enable the feature:

```elixir
config :dwarpal,
  token_signing_secret: System.fetch_env!("DWARPAL_TOKEN_SIGNING_SECRET"),
  api_tokens: [enabled: true]
```

`api_tokens.enabled` is also a runtime setting (`Dwarpal.Settings`), and the
feature stays off while `token_signing_secret` is unset — so a missing secret
can never silently leave the API open. `Dwarpal.ApiTokens.enabled?/0` reports
the combined state.

## Token types

- **Access token** — short-lived (`tokens.access_ttl_minutes`, default 15) and
  **signed** (`Plug.Crypto`, HMAC with the signing secret). It carries the user
  id and scopes and is verified with no database hit, so it cannot be revoked
  before it expires. Minted at sign-in and on refresh; it has full user access.
- **Refresh token** — long-lived (`tokens.refresh_ttl_days`, default 30, also a
  runtime setting) and **opaque**, stored only as a SHA-256 hash.
  `Dwarpal.ApiTokens.refresh/1` exchanges it for a new pair and rotates it, so a
  stolen refresh token is good only until its first legitimate reuse.
- **Personal access token** (TK-01) — a user-created opaque token (prefixed
  `dwp_`), stored hashed, used directly as the bearer credential, with its own
  name, scopes and expiry. The generated `/users/settings/api-tokens` screen
  creates, lists and revokes them; the raw value is shown once.
- **Service token** (TK-02) — a token for a *service*, not a user, for
  server-to-server calls (the Python/FastAPI worker case). Opaque (prefixed
  `dws_`), stored hashed, used directly as the bearer credential, with a service
  name and its own scopes. It may be non-expiring. See **Service tokens** below.

Nothing reversible is stored: access tokens are stateless, and refresh,
personal and service tokens are stored as hashes (`dwarpal_api_tokens` for user
tokens, `dwarpal_service_tokens` for service tokens).

## Accepting tokens on a pipeline (AT-03)

Each router pipeline decides which credentials it accepts by which plug it runs.
The `:browser` pipeline reads the session cookie with
`fetch_current_scope_for_user`; an API pipeline reads a bearer token with
`fetch_api_token`:

```elixir
pipeline :api_authenticated do
  plug :fetch_api_token
  plug :require_authenticated_api   # 401 JSON instead of a redirect
end
```

To accept **both** a cookie and a bearer token on one pipeline, run both fetch
plugs — the cookie sets the scope first, and `fetch_api_token` overrides it when
a valid bearer token is present.

`fetch_api_token` accepts a user token *or* a service token (TK-02), so a
pipeline that runs it accepts either. The authenticated principal is on the
request scope: a user token sets `current_scope.user`, a service token sets
`current_scope.service`. `require_authenticated_api` passes for either;
`Dwarpal.Scope.signed_in?/1` is true only for a user, so code that needs a human
user (not a service) should check that.

`require_scope/2` gates a route on a scope carried by the token (a full-access
access token passes every check):

```elixir
scope "/api", MyAppWeb do
  pipe_through [:api, :api_authenticated]
  get "/reports", ReportController, :index
end
```

Inside the controller, `plug :require_scope, "reports:read"` rejects a token
that lacks the scope with `403` and `{"error": "insufficient_scope"}`. Scopes
are plain strings your app defines; Dwarpal only stores and checks them.

## The generated endpoints

`mix dwarpal.gen.ui` adds a token controller and routes:

- `POST /api/tokens` — sign in with `email` and `password`, receive
  `{access_token, refresh_token, token_type, access_expires_at}`. An account
  with two-factor on is refused (`403 two_factor_required`), since a token would
  skip the second factor.
- `POST /api/tokens/refresh` — exchange `{refresh}` for a new pair.
- `GET /api/me` — the current principal, user or service.

## Service tokens (TK-02)

Service tokens authenticate a backend — a worker, a cron job, another service —
rather than a person. There is no sign-in flow and no refresh: a service token
is a single long-lived credential you provision on the server and drop into the
service's configuration. Turn the feature on with its own flag:

```elixir
config :dwarpal,
  token_signing_secret: System.fetch_env!("DWARPAL_TOKEN_SIGNING_SECRET"),
  service_tokens: [enabled: true]
```

Provision them with `mix dwarpal.service_token`, run on the server:

```
mix dwarpal.service_token create worker --scopes reports:read,reports:write
mix dwarpal.service_token create worker --expires-in-days 90
mix dwarpal.service_token list
mix dwarpal.service_token revoke <id>
```

`create` prints the raw `dws_…` token once; copy it into the service's
environment. Without `--expires-in-days` the token never expires. The worker
then calls your API with `Authorization: Bearer dws_…`, and any pipeline running
`fetch_api_token` accepts it. (A management UI arrives with the admin console;
until then the mix task is the surface.)

## Issuing from your own code

```elixir
pair = Dwarpal.ApiTokens.issue_pair(user)
# => %{access: "...", refresh: "dwp_...", access_expires_at: ~U[...]}

{:ok, {token, raw}} =
  Dwarpal.ApiTokens.create_personal_token(user, %{name: "CI", scopes: ["reports:read"]})

{:ok, {service_token, raw}} =
  Dwarpal.ServiceTokens.create_token("worker", %{scopes: ["reports:read"]})
```

Rotating `token_signing_secret` invalidates every outstanding access token;
refresh, personal and service tokens keep working, because they are verified by
hash, not signature.
