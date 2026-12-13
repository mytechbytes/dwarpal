# Join by email domain

A workspace can let anyone with a company email join automatically, instead of
inviting them one by one. The workspace **claims** a domain, **verifies** it
with a DNS record, and then any account whose confirmed email is at that domain
becomes a member the next time they sign in. See `Dwarpal.Workspaces.Domains`.

The feature is off until you switch it on, both in config and as a runtime
setting:

```elixir
# config/runtime.exs
config :dwarpal, domains: [enabled: true]
```

`domains.enabled` is also a runtime setting, so you can flip it per environment
without a deploy.

## Why verification

Turning "I have an email at this domain" into "I am a member of this workspace"
is only safe if the workspace genuinely controls the domain. Otherwise anyone
could claim `your-company.com` and harvest your staff as they sign in. So a
claimed domain admits **no one** until it is verified, and a verified domain
belongs to exactly **one** workspace.

## Claiming and verifying

All management needs the `members:manage` permission.

```elixir
{:ok, domain} = Dwarpal.Workspaces.Domains.claim_domain(scope, "example.com")

# Publish a DNS TXT record on example.com:
#   dwarpal-verify=<domain.verification_token>

{:ok, domain} = Dwarpal.Workspaces.Domains.verify_domain(scope, domain.id)
```

`claim_domain/2` refuses a public email provider (`gmail.com`, `outlook.com`,
…) with `{:error, :blocked_domain}` — set your own list with
`config :dwarpal, domains: [blocklist: [...]]` — and a domain another workspace
already verified with `{:error, :taken}`. `verify_domain/2` reads the domain's
DNS TXT records and returns `{:error, :dns_unverified}` until the record is
live.

## The join policy

Verifying a domain does not admit anyone on its own. Turn on auto-join and pick
the role new members get:

```elixir
Dwarpal.Workspaces.Domains.set_policy(scope, domain.id,
  auto_join: true,
  join_role: "member",
  include_subdomains: false
)
```

- `auto_join` — off by default; nobody joins until it is on.
- `join_role` — the role a joiner receives. It must be one the actor can grant,
  and can **never** be `owner`.
- `include_subdomains` — when on, `alice@eu.example.com` matches `example.com`.
  Off by default: only the exact domain matches.

## How joining happens

`Dwarpal.Workspaces.Domains.join_by_domain/1` runs on every sign-in (from
`Dwarpal.Auth.create_session/3`, wrapped so a failure can never block a login).
It adds the account to every workspace whose verified, auto-join domain matches
their confirmed email, skipping:

- a workspace they already belong to (their existing role is untouched);
- a workspace where they have an open invitation — the invitation's roles are
  more specific, so **it wins**;
- a suspended or soft-deleted workspace;
- a workspace already at its seat limit (see **Plan limits**).

Each join is audited as `member.joined` with `via: "domain"` and runs your
`c:Dwarpal.Callbacks.member_joined/2` callback, exactly like an accepted invite.

## Turning it off

Disabling the feature, removing a domain, or turning off `auto_join` stops
**new** joins only. Members already added stay — switching the feature off does
not remove anyone, just as switching off an app keeps its data.
