# Roles, members and invitations

## Permissions and roles

A permission is a string shaped `resource:action`, such as `"invoice:create"`.
A role is a name that stands for a set of permissions. You define both in
config; there are no permissions inside Dwarpal's code other than the few it
checks for its own screens (`members:manage`, `apps:manage`, `settings:edit`,
`audit:read`, and `workspace:delete` for soft-deleting a workspace). Because the
`owner` role is `:all`, it holds `workspace:delete` without listing it; grant it
to another role to let non-owners delete a workspace.

```elixir
config :dwarpal,
  roles: [
    owner: :all,
    admin: ["members:manage", "apps:manage", "settings:edit", "invoice:read", "invoice:create"],
    member: ["invoice:read", "invoice:create"],
    viewer: ["invoice:read"]
  ]
```

- A role named `:owner` is required. `:all` grants every permission, including
  ones you add later.
- A membership can hold several roles; its permissions are their union.
- A role that is no longer in config grants nothing.

The permissions are loaded with the scope, so checking one never queries the
database:

```elixir
Dwarpal.can?(scope, "invoice:create")        # true or false
Dwarpal.authorize!(scope, "invoice:delete")  # raises Dwarpal.ForbiddenError (403)
```

Guard whole routes with `Dwarpal.Workspaces.Plugs.require_permission/2` for
controllers and `{Dwarpal.Auth.LiveHooks, {:require_permission, "invoice:read"}}`
for LiveViews. A page that is already open is closed when the user's role
changes, as long as you set `pubsub` in config.

Show or hide part of a page with the component, and still guard the action:

```heex
<.can scope={@current_scope} permission="invoice:create">
  <.link navigate={~p"/invoices/new"}>New invoice</.link>
  <:otherwise>You can view invoices but not create them.</:otherwise>
</.can>
```

## Platform roles

For the people who run the product (`platform_admin`, `support`). They are kept
apart from workspace roles and give no access to any workspace's data.

```elixir
user = Dwarpal.Accounts.get_user_by_email("you@example.com")
{:ok, _} = Dwarpal.Platform.grant(user, "platform_admin")

Dwarpal.platform_can?(scope, "platform_users:read")
```

There is no screen for this version: grant a role from a console or a release
task.

## Members

```elixir
Dwarpal.Members.list(scope)
Dwarpal.Members.change_roles(scope, user_id, ["admin"])
Dwarpal.Members.remove(scope, user_id)
Dwarpal.Members.leave(scope)
Dwarpal.Members.transfer_ownership(scope, user_id)
```

These rules are enforced for you:

- Changing roles and removing others needs `members:manage`, read from the
  database for each change, so a stale scope cannot be used after a demotion.
- Nobody can grant a role, or change or remove a member, beyond what their own
  roles allow. An admin cannot make anyone an owner, or touch an owner.
- The last owner cannot be demoted, removed or leave, even when two people try
  at the same moment.
- A personal workspace cannot be left.

### Transferring ownership (WS-09)

```elixir
# The acting owner keeps their other roles and the target becomes an owner.
Dwarpal.Members.transfer_ownership(scope, user_id)

# When "owner" is the acting owner's only role, say what they keep.
Dwarpal.Members.transfer_ownership(scope, user_id, outgoing_roles: ["admin"])
```

Only an owner may transfer ownership. The target gains the `owner` role and the
acting owner steps down, keeping their other roles (or the `outgoing_roles` you
pass). Because the target is made an owner in the same step, there is always an
owner afterwards, so the last-owner rule is never tripped.

## Invitations

```elixir
Dwarpal.Invitations.invite(scope, "bo@example.com", ["member"], &url(~p"/invitations/#{&1}"))
Dwarpal.Invitations.resend(scope, id, url_fun)
Dwarpal.Invitations.revoke(scope, id)
Dwarpal.Invitations.list(scope)
```

The email holds a single-use link, stored hashed, that expires after
`invitations: [ttl_days: 7]`. Inviting an address again replaces its open
invitation.

Only an account whose **verified** email equals the invited address can accept,
whatever the sign-in method, so a forwarded link is no use to someone else.
Someone with an account signs in and calls `accept/2`. Someone new calls
`register_and_accept/2`; following the link proves they own the inbox, so the
account starts verified.

Nobody can invite with roles beyond their own, and sending is rate limited
(see [Security and audit](security-and-audit.md)).

### Bulk invite from CSV (IN-03)

```elixir
csv = """
alice@example.com,member
bob@example.com,manager,viewer
"""

{:ok, results} = Dwarpal.Invitations.bulk_invite(scope, csv, &url(~p"/invitations/#{&1}"))
```

One invitation per line: the email first, then the roles. A header line (a
first cell of `email`) is skipped and blank lines are ignored. The result is a
per-row report in file order — each `%{line:, email:, result:}` where `result`
is `{:ok, invitation}` or `{:error, reason}` — so a bad row never stops the
others; a `:duplicate` result marks an address repeated in the file. The row
count may not exceed `invitations: [max_bulk_rows: 100]` (also the runtime
setting `invitations.max_bulk_rows`); over it, nothing is sent.

## Events

```elixir
config :dwarpal, callbacks: MyApp.DwarpalCallbacks

defmodule MyApp.DwarpalCallbacks do
  @behaviour Dwarpal.Callbacks

  @impl true
  def member_joined(workspace, user), do: MyApp.Welcome.send(workspace, user)
end
```

Callbacks are `workspace_created/1`, `member_joined/2` and `member_removed/2`,
all optional.
