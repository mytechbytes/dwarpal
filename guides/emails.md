# Emails

Dwarpal does not deliver mail itself. It builds a `Swoosh.Email` and calls
`deliver/1` on your app's mailer.

## Set it up

```elixir
config :dwarpal,
  mailer: MyApp.Mailer,
  endpoint: MyAppWeb.Endpoint,
  email: [from: {"My App", "no-reply@example.com"}]
```

Put the mailer's adapter and its secrets in your own `config/runtime.exs`, as for
any Swoosh mailer. Without `:mailer`, a sign-in email raises, while
notifications and security notices are simply not sent.

## What is sent

| Kind | When | Other assigns |
|---|---|---|
| `:confirmation` | a new user must verify their address | `:name`, `:url` |
| `:magic_link` | sign-in by link | `:name`, `:url` |
| `:reset_password` | password reset | `:name`, `:url` |
| `:change_email_instructions` | to the new address of an email change | `:name`, `:url` |
| `:change_email_notice` | to the old address | `:name`, `:new_email` |
| `:invitation` | invitation to a workspace | `:workspace`, `:inviter`, `:expires_at`, `:url` |
| `:lockout` | password sign-in paused | `:name`, `:minutes` |
| `:new_device` | sign-in from a new device (off by default) | `:name`, `:device`, `:ip` |
| `:password_changed` | password changed (off by default) | `:name` |
| `:notification` | one of your [notifications](notifications.html) | `:title`, `:body`, `:url` |
| `:reauth` | confirm it is you | `:name`, `:url` |

Every kind also has `:email` and `:locale`. For the two notices that are off by
default, see [security emails](security-and-audit.html#security-emails).

## Change the wording

Get an editable copy of the default templates:

```bash
mix dwarpal.gen.ui --only emails
```

Then point Dwarpal at your module:

```elixir
config :dwarpal, email: [from: {"My App", "no-reply@example.com"}, templates: MyApp.Emails]
```

To change only a few messages, write a module with those clauses and hand the
rest to the default:

```elixir
defmodule MyApp.Emails do
  @behaviour Dwarpal.Email.Templates

  @impl true
  def render(:invitation, %{workspace: workspace, url: url}) do
    {"Join #{workspace}", "Accept your invitation:\n\n#{url}\n"}
  end

  def render(kind, assigns), do: Dwarpal.Email.Default.render(kind, assigns)
end
```

`render/2` returns `{subject, text}` or `{subject, text, html}`. The recipient's
language is in `assigns.locale`; translating your own wording is up to you (the
default covers English and Hindi).

## HTML

When a template returns no HTML, Dwarpal makes an HTML part from the text, with
your brand colour and logo, the support address and the social links. A
paragraph that is only the `:url` becomes a button. Send text only with
`email: [html: false]`.

## Headers and wrapping

A hook sees every message just before it is delivered:

```elixir
defmodule MyApp.MailHeaders do
  @behaviour Dwarpal.Email.Hook

  @impl true
  def prepare(email, _kind, _assigns) do
    Swoosh.Email.reply_to(email, "help@example.com")
  end
end
```

```elixir
config :dwarpal, email: [hook: MyApp.MailHeaders]
```

## Sending in the background

With `email: [async: true]`, sign-in link, password reset and sign-up emails are
sent from a background task, so the response time does not reveal whether an
address has an account. A failed send is logged. See
[security and audit](security-and-audit.html#sending-email-in-the-background).

## Preview and test

A platform administrator with `platform_settings:manage` can preview every
message at `/admin/email` and send one to their own address. In code:

```elixir
{subject, text, html} = Dwarpal.Email.Templates.preview(:invitation, "hi-IN")
```

In your tests, use Swoosh's test adapter. With `async: true`, wait before looking
at the mailbox:

```elixir
:ok = Dwarpal.Accounts.await_deliveries()
```
