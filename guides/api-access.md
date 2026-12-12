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

Nothing reversible is stored: access tokens are stateless, and refresh and
personal tokens live in `dwarpal_api_tokens` as hashes.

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
- `GET /api/me` — the current bearer user.

## Issuing from your own code

```elixir
pair = Dwarpal.ApiTokens.issue_pair(user)
# => %{access: "...", refresh: "dwp_...", access_expires_at: ~U[...]}

{:ok, {token, raw}} =
  Dwarpal.ApiTokens.create_personal_token(user, %{name: "CI", scopes: ["reports:read"]})
```

Rotating `token_signing_secret` invalidates every outstanding access token;
refresh and personal tokens keep working, because they are verified by hash, not
signature.
