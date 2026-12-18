# Choosing how your app uses workspaces

Dwarpal does two jobs: it knows **who the user is** (accounts, sign-in,
sessions, audit), and it knows **which workspace they are working in** (members,
roles, invitations, data isolation). Not every app needs the second job, so you
choose, with one setting:

```elixir
config :dwarpal, tenancy: :none        # or :personal, or :workspaces (default)
```

| | `:none` | `:personal` | `:workspaces` |
|---|---|---|---|
| Sign-in, sessions, OAuth, audit, rate limits | yes | yes | yes |
| Platform roles (`platform_admin`, `support`) | yes | yes | yes |
| A workspace per user | no | yes, made when the email is verified | optional (`workspace.personal_workspace`) |
| People create more workspaces, invite members | no | no | yes |
| Workspace roles, members, invitations, apps | no | no | yes |
| Dwarpal's workspace screens and `/w/:slug` routes | no | no | yes |
| Row-level security on tenant tables | off | available | available |
| Where the workspace comes from | none | `Resolver.Personal`, nothing in the URL | `Resolver.Slug`, `/w/:slug` |

## Which one

- **`:none`** when the data belongs to a person: notes, invoices a freelancer
  sends, a personal tracker. You still get everything about accounts. You
  filter your own tables by `user_id`.
- **`:personal`** when the data belongs to a person today, but you want it in a
  workspace table now so that sharing can come later, or when you want row-level
  security to keep users apart in the database.
- **`:workspaces`** when people work together: teams, companies, clients. This
  is what Dwarpal 0.1 did, and it is the default.

Moving up is supported and keeps your data
([Upgrading](upgrading.md#adding-workspaces-to-an-app-that-has-none)). Moving
down is done by hand.

## Setting it up

The installer takes the mode, writes it to config, and copies only what that
mode needs:

```bash
mix igniter.install dwarpal --tenancy none
mix ecto.migrate
```

Without Igniter, `mix dwarpal.gen.migrations --tenancy none` and
`mix dwarpal.gen.ui --tenancy none` do the same, and your router calls
`dwarpal_routes(:none)`. When `--tenancy` is left out, the generators use the
mode in config.

## `:none`: the data belongs to the user

Load the user with the usual pipeline and filter by owner:

```elixir
scope "/", MyAppWeb do
  pipe_through [:browser, :require_authenticated_user]
  live "/notes", NoteLive.Index
end
```

```elixir
def list_notes(scope) do
  Note |> Dwarpal.Query.owned(scope) |> Repo.all()
end

def create_note(scope, attrs) do
  %Note{}
  |> Note.changeset(attrs)
  |> Dwarpal.Query.put_owner(scope)
  |> Repo.insert()
end
```

`owned/3` and `put_owner/3` use the `user_id` column; pass `column: :author_id`
for another. `put_owner` replaces an owner that came from a form, so a user
cannot write a row for somebody else. `Dwarpal.Query.user_id!/1` raises
`Dwarpal.MissingScopeError` when nobody is signed in.

Two things to know:

- There is no row-level security behind `owned/3`. A forgotten filter shows
  other people's rows, so test each query (see [Testing](testing.md)).
- Anything that needs a workspace (`Dwarpal.Workspaces`, invitations, apps)
  raises `Dwarpal.TenancyError`, with a message that says how to turn
  workspaces on. Config that needs workspaces is refused at boot, so a
  contradiction shows up when the app starts, not in production traffic.

Platform roles still work, and `Dwarpal.Audit.list_platform/2` reads the whole
audit log for staff who hold `platform_audit:read`.

## `:personal`: one workspace per user

Every user gets a workspace when they verify their email, and it is found with
nothing in the URL:

```elixir
pipeline :personal_workspace do
  plug :fetch_current_workspace
end

scope "/", MyAppWeb do
  pipe_through [:browser, :require_authenticated_user, :personal_workspace]
  live "/notes", NoteLive.Index
end
```

With `tenancy: :personal` the plug uses the personal resolver by itself. In a
LiveView session add `{Dwarpal.Auth.LiveHooks, :require_workspace}`.

`current_scope` then holds the workspace, and `Dwarpal.Query.scoped/2` and
`put_workspace/2` filter and set `workspace_id` as they do for any workspace.
Dwarpal copies no workspace screens in this mode, since there are no members to
manage; only the account screens.

Users who signed up before you chose `:personal` get a workspace the first time
they make a request, and `mix dwarpal.tenancy.backfill` makes them all at once.

## `:workspaces`: teams

Everything in [Workspaces and data isolation](workspaces.md),
[Roles and members](roles-and-members.md) and [Apps](apps.md).

## Resolving by subdomain (WS-05)

By default a workspace is the `:slug` in the URL (`/w/acme/...`). To put it in
the host instead — `acme.app.com` is the `acme` workspace — point the resolver
at the built-in subdomain resolver and name your base domain:

```elixir
config :dwarpal,
  workspace: [
    resolver: Dwarpal.Workspaces.Resolver.Subdomain,
    subdomain: [base: "app.com", reserved: ["www"]]
  ]
```

Mount the workspace screens at the **root** of the subdomain (a scope through
`fetch_current_workspace`, with no `/w/:slug` in the path); the plug already
reads the host. The resolver is strict: the base domain itself (`app.com`), a
reserved subdomain (`www.app.com`), an unrelated host and a deeper host
(`a.b.app.com`) all resolve to no workspace, so keep your marketing and root
pages on the base domain in a scope that does not run `fetch_current_workspace`.
Links within a workspace stay host-relative — `Dwarpal.Workspaces.path(workspace,
"/members")` is `"/members"` — so to link to a *different* workspace, build that
subdomain's host yourself. Membership is still checked when the scope loads, so
mapping a host to a workspace never grants access on its own. See
`Dwarpal.Workspaces.Resolver.Subdomain`; custom domains (WS-06) are
`Dwarpal.Workspaces.Resolver.CustomDomain`.

## Dedicated instance (WS-15)

The same code runs as shared, many-workspace SaaS or as a dedicated instance for
one tenant — config alone decides. Name the one workspace's slug:

```elixir
config :dwarpal, workspace: [dedicated: "acme"]
```

Now every request resolves to that workspace (`Dwarpal.Workspaces.Resolver.Dedicated`
is selected automatically, whatever the URL slug or host), and
`Dwarpal.Workspaces.dedicated?/0` is true so the generated UI hides the workspace
switcher and "create workspace". Links keep the usual `/w/acme/...` paths, so the
router is unchanged; set `resolver:` yourself if you want a different scheme (for
example serving the workspace at the host root). Provision the one workspace
ahead of the deploy (a seed or release task), and its members as usual — by
invitation or email-domain auto-join. Membership is still checked when the scope
loads, so pinning the instance to a workspace grants no access on its own.

## Mixing

The mode is one setting for the whole app. If you need both kinds of data (some
tables per user, some per workspace), use `:workspaces` and keep the per-user
tables on `user_id` with `Dwarpal.Query.owned/3`; the two filters do not
interfere.

## Reference

- `Dwarpal.Tenancy` lists the modes and what each changes.
- `Dwarpal.Workspaces.Resolver` is how a request finds its workspace.
- `Dwarpal.Config` lists every option, including `tenancy`.
