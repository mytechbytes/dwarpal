# Roles, members and invitations

## Permissions and roles

A permission is a string shaped `resource:action`, such as `"invoice:create"`.
A role is a name that stands for a set of permissions. You define both in
config; there are no permissions inside Dwarpal's code other than the few it
checks for its own screens (`members:manage`, `apps:manage`, `settings:edit`,
`audit:read`, and `workspace:delete` for soft-deleting a workspace). Because the
`owner` role is `:all`, it holds `workspace:delete` without listing it; grant it
to another role to let non-owners delete a workspace. Exporting and importing
lists has permissions of its own: see [Import and export](import-export.md).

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

Grant the roles themselves from a console or a release task; everything else a
platform operator needs has a screen (see below).

### Platform admin console (AD-02)

The generated UI ships an admin console at `/admin`, for platform operators
rather than workspace members. It has two screens, each guarded by a platform
permission:

- `/admin/users` — search accounts by email or name, suspend or lift a
  suspension, and reset a user's sign-in. Viewing needs `platform_users:read`
  (the `support` role has it); acting needs `platform_users:manage` (only
  `platform_admin`). When impersonation (AD-03) is on, an operator with
  `platform_users:impersonate` also gets a link to view the app as the user.
- `/admin/workspaces` — search workspaces and suspend or lift a suspension
  (WS-10). Viewing needs `platform_workspaces:read`; acting needs
  `platform_workspaces:suspend`. This screen only exists where the app has
  workspaces.

The backend is `Dwarpal.Admin`:

```elixir
Dwarpal.Admin.search_users(scope, "ada@")
Dwarpal.Admin.suspend_user(scope, user_id)
Dwarpal.Admin.reset_sign_in(scope, user_id)
```

Suspending a user blocks every way in — password, magic link and any live
session — until it is lifted. Resetting a sign-in ends all of the user's
sessions and clears a failed-attempt lockout, so they can start fresh. Both are
written to the audit log.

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

### Using one role at a time

By default a person holds all their roles at once. With
`config :dwarpal, role_switching: true`, someone with two or more works in one of
them, picked in the top bar, and only its permissions apply. The choice is
remembered per workspace; until they choose, it is their role with the most
permissions. API tokens, API keys and notifications use all their roles.
In code: `Dwarpal.Members.switch_role/2`, `Dwarpal.Scope.roles/1` and
`Dwarpal.Scope.has_role?/2`.

### People who do not sign in

Some people belong to a workspace without using it: they are assigned work, sit
in departments and have a manager. **Add person** on the Members screen records
one with a name and, optionally, an email
(`Dwarpal.Members.create_person/2`). They count towards seats and cannot be an
owner. Their `user.email` is `nil` and the address, if any, is in
`user.contact_email`, which reserves nothing. Show them with
`Dwarpal.Accounts.User.label/1` or their name.

**Turn on sign-in** emails a link (`Dwarpal.Members.invite_to_sign_in/4`). Using
it within 7 days makes the address theirs, verified, and they set a password.

### Switching a member's access off

**Switch off access** closes this workspace to a member who stays on the list,
keeping their roles and departments. Their account and other workspaces are not
affected (`Dwarpal.Members.disable_access/2`, `enable_access/2`). Not for
yourself or an owner. Audit: `member.added`, `member.access_disabled`,
`member.access_enabled`, `user.sign_in_enabled`.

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
setting `invitations.max_bulk_rows`, which a workspace may lower but not raise);
over it, nothing is sent. Each person invited counts against
`rate_limits: [bulk_invite: {200, :hour}]`, per workspace.

## Custom roles (RP-08)

The config `:roles` are the same for every workspace. A workspace can also
define **its own roles** in the database, on top of the config ones, once you
turn the feature on:

```elixir
config :dwarpal, custom_roles: [enabled: true]
```

Custom roles are managed with `Dwarpal.Roles` and need the `roles:manage`
permission (the owner holds it through `:all`; the default `admin` role has it):

```elixir
{:ok, role} = Dwarpal.Roles.create(scope, %{name: "billing", permissions: ["invoice:read", "invoice:pay"]})
Dwarpal.Roles.update(scope, role.id, %{permissions: ["invoice:read"]})
Dwarpal.Roles.delete(scope, role.id)
```

The rules that keep this safe:

- **Additive, never overriding.** A custom role is a new name. It may not reuse
  a config role name (`owner`, `admin`, …) — those are reserved.
- **Within reach.** A custom role may grant only permissions the person creating
  it already holds, and never `:all`. So a custom role can't hand out more access
  than its author has. Changing or deleting a role also takes every permission
  the role holds. `Dwarpal.Roles.grantable_permissions/1` lists what the
  acting user may grant, for a management screen.
- **Assignable like any role.** Once created, a custom role goes to members and
  invitations exactly as a config role does.
- **Deleting strips it.** Deleting a role in use removes it from the members who
  hold it; they keep their other roles, matching how a removed config role
  grants nothing.

Changing or deleting a custom role publishes a `roles_changed` event (see below),
so open pages re-resolve the permissions of anyone holding it. Custom roles only
exist where there are workspaces.

## Departments and managers

Members can also be organised into departments and given a manager, switched on
with `config :dwarpal, departments: [enabled: true]`. That is separate from
roles and gives no permissions: see [departments](departments.md).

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
