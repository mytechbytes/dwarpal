# Webhooks

Send events in a workspace to the customer's own servers. Off until you declare
events.

## Set up

```elixir
config :dwarpal,
  encryption_key: System.fetch_env!("DWARPAL_ENCRYPTION_KEY"),
  webhooks: [events: ["invoice.sent"]]

config :my_app, Oban, queues: [webhooks: 5]
```

Secrets are stored encrypted, so `encryption_key` is required. Run
`mix dwarpal.gen.migrations` and `mix ecto.migrate`.

Workspace members with `webhooks:manage` add endpoints at `/w/:slug/webhooks`.

## Emit an event

```elixir
Dwarpal.Webhooks.emit(scope, "invoice.sent", %{"invoice_id" => invoice.id})
```

Call it inside your own transaction and nothing is sent unless that commits. An
event you did not declare raises. Send ids, not personal data. Dwarpal also
emits `member.joined` and `member.removed`.

## What the receiver gets

A JSON `POST` with your payload plus `event` and `delivery_id`, and these
headers:

| Header | Value |
|---|---|
| `x-dwarpal-event` | the event name |
| `x-dwarpal-delivery` | the delivery id, the same on every retry |
| `x-dwarpal-timestamp` | unix seconds |
| `x-dwarpal-signature` | `sha256=` and the hex HMAC-SHA256 of `<timestamp>.<body>` |

## Check the signature

Use the raw body, before any JSON parsing.

```elixir
def valid?(secret, timestamp, body, signature) do
  mac = :crypto.mac(:hmac, :sha256, secret, "#{timestamp}.#{body}")
  expected = "sha256=" <> Base.encode16(mac, case: :lower)

  abs(System.os_time(:second) - String.to_integer(timestamp)) <= 300 and
    Plug.Crypto.secure_compare(expected, signature)
end
```

Answer with a 2xx status, and ignore a delivery id you have already handled.

## Retries and failures

With Oban a delivery is tried up to 8 times with back-off. After
`disable_after` (5) deliveries in a row fail for good, the endpoint is switched
off and the workspace is notified.

## Rotate a secret

For `rotation_hours` (24) after a rotation, `-signature` is still made with the
**old** secret and `x-dwarpal-signature-next` with the new one. Accept either,
and switch at any time within that window.

## Without Oban

Set `oban: false`. Nothing is sent until your own job calls
`Dwarpal.Webhooks.deliver(delivery_id, final: true)`.

## Safety

Only public `https` addresses are called, checked when saved and at each
delivery, and the connection goes to the address that was checked. Redirects are
not followed. `allow_insecure: true` turns these checks off and is for tests
only.
