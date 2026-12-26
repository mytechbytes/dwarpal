# Workspace API keys

Let a customer's servers call your API as their workspace, with no user. For
tokens that act as a person, see [API access](api-access.md).

## Set up

```elixir
config :dwarpal,
  api_keys: [scopes: ["invoice:read"], modes: [:bearer, :signed]],
  encryption_key: System.fetch_env!("DWARPAL_ENCRYPTION_KEY")  # for :signed
```

```elixir
# router.ex
import Dwarpal.ApiKeys

pipeline :workspace_api do
  plug :accepts, ["json"]
  plug :require_api_key, "invoice:read"
end
```

```elixir
# endpoint.ex: a signature covers the exact bytes, so keep them
plug Plug.Parsers,
  parsers: [:urlencoded, :multipart, :json],
  pass: ["*/*"],
  json_decoder: Phoenix.json_library(),
  body_reader: {Dwarpal.ApiKeys, :read_body, []}
```

Members with `api_keys:manage` create keys at `/w/:slug/api-keys`. The secret is
shown once.

In the controller, `conn.assigns.current_scope` has the workspace and the key's
permissions, and no user. Use it as you would a signed-in scope.

## Bearer keys

```bash
curl -H "Authorization: Bearer $API_KEY" https://example.com/api/invoices
```

## Signed requests

The secret never travels. The timestamp must be within five minutes.

```bash
TS=$(date +%s)
BODY='{"number":"INV-1"}'
SIG=$(printf '%s.%s' "$TS" "$BODY" | openssl dgst -sha256 -hmac "$SECRET" | awk '{print $NF}')

curl https://example.com/api/invoices \
  -H "content-type: application/json" \
  -H "x-dwarpal-key: $KEY_ID" \
  -H "x-dwarpal-timestamp: $TS" \
  -H "x-dwarpal-signature: sha256=$SIG" \
  -d "$BODY"
```

## Responses

| Status | Meaning |
|---|---|
| 401 | unknown, disabled or expired key, bad signature, or `stale` timestamp |
| 403 | the key lacks the permission |
| 429 | over `rate_limits: [api_key: {120, :minute}]`; see `retry-after` |

Keys of a suspended or deleted workspace stop working.

## Rules for scopes

A key holds only permissions its creator had when making it, and keeps them if
the creator later loses them. It cannot hold Dwarpal's management permissions,
such as `members:manage`.

## Moving existing keys in

`Dwarpal.ApiKeys.import_signed_key/2` keeps a signing key's id and secret, so
its owner changes nothing. Set `header_prefix` if your headers differ.
