# Departments

A workspace can organise its people into departments: a tree of departments, a
set of roles inside each one, and one manager per person. Departments are for
organising and reporting. They do not change what anyone may do: permissions
stay workspace-wide (see [roles and members](roles-and-members.md)).

Departments are optional and come with the package, so upgrades bring their
fixes. Switch them on and add their tables:

```elixir
config :dwarpal, departments: [enabled: true]
```

```bash
mix dwarpal.gen.migrations --departments
mix ecto.migrate
```

While they are off, their screens answer "not found" and the menu has no entry.

## Keeping your own copy

To change how departments work, copy the code into your app and it is yours:

```bash
mix dwarpal.gen.departments
```

It copies, under your app's names:

| What | Where |
| --- | --- |
| The tree, roles, people and reporting lines | `lib/my_app/departments.ex` and `lib/my_app/departments/*.ex` |
| The migrations (four) | `priv/repo/migrations/*_departments_*.exs` |
| The screens that show departments, which then use your copy | `lib/my_app_web/` |
| Tests for all of it | `test/my_app/departments/` |

Nothing that exists is replaced. A file that is there and differs is shown as a
diff and kept unless you answer `y` (the default is no). Upgrades do not touch a
copy. `mix dwarpal.install --departments` turns departments on without copying,
unless your app has its own copies of the screens.

Then give the roles that may manage departments the `departments:manage`
permission. The owner holds it through `:all`:

```elixir
config :dwarpal, roles: [admin: ["members:manage", "departments:manage", ...]]
```

Reading is open to every member of the workspace. Changing anything needs
`departments:manage`. The deepest a tree may go is
`config :dwarpal, Dwarpal.Departments, max_depth: 8` (8 when unset; a copy reads
`config :my_app, MyApp.Departments`). Departments only
exist where there are workspaces: an app with `tenancy: :none` or `:personal`
cannot add them.

The examples below use `Dwarpal.Departments`; in an app with its own copy it is
`MyApp.Departments`.

## The tree

A department has a name, an optional code, and an optional parent. It has at
most one parent, so the departments form a tree.

```elixir
{:ok, eng} = Dwarpal.Departments.create(scope, %{name: "Engineering", code: "ENG"})
{:ok, platform} = Dwarpal.Departments.create(scope, %{name: "Platform", parent_id: eng.id})

Dwarpal.Departments.tree(scope)              # nested, top level first
Dwarpal.Departments.ancestors(scope, platform.id)
Dwarpal.Departments.descendants(scope, eng.id)
Dwarpal.Departments.move(scope, platform.id, nil)   # to the top level
```

- Names are unique among siblings and codes are unique in a workspace, both
  ignoring case.
- A move that would put a department inside itself or one of its own is refused
  with `:cycle`. One that would pass `max_depth` is refused with `:too_deep`.
- Departments are never deleted. `archive/2` hides a department from the
  default lists: its people stay in it and it takes no new ones. Archiving a
  department that still has active child departments returns `:has_children`;
  `restore/2` returns `:archived` while the parent is still archived.

Changes to the shape of the tree take a lock for the workspace, so two people
moving departments at the same moment cannot make a loop.

## Roles in a department

Each department has its own roles, such as "Project Manager" or "QA". A role can
limit how many people hold it:

```elixir
alias Dwarpal.Departments.Roles

{:ok, pm} = Roles.create(scope, eng.id, %{name: "Project Manager", max_members: 1})
{:ok, qa} = Roles.create(scope, eng.id, %{name: "QA", max_members: 10})
{:ok, dev} = Roles.create(scope, eng.id, %{name: "Developer"})     # no limit

Roles.list(scope, eng.id)        # each role has `holders` filled in
```

- A limit cannot be lowered below the number of people who hold the role now
  (`:over_capacity`).
- Roles are archived, never deleted. People keep an archived role, and nobody
  new can be given it.
- A department head is simply someone in a role limited to one person.

## People in a department

A person must already be a member of the workspace. They can be in many
departments, with one role in each, and exactly one of them is their primary
department.

```elixir
alias Dwarpal.Departments.Members

{:ok, _} = Members.add(scope, eng.id, user.id, pm.id)
{:ok, _} = Members.add(scope, support.id, user.id, agent.id, primary: true)
{:ok, _} = Members.change_role(scope, eng.id, user.id, qa.id)
{:ok, _} = Members.set_primary(scope, eng.id, user.id)
{:ok, _} = Members.remove(scope, eng.id, user.id)

Members.list(scope, eng.id, include_descendants: true)
Members.for_user(scope, user.id)       # primary first
```

- The first department a person joins becomes their primary one. If their
  primary department is removed, they have none until `set_primary/3` picks one;
  the next department they join becomes primary.
- Adding someone to a full role returns `:role_full`. The role's row is locked
  while the people are counted, so two people added at the same moment cannot
  both take the last place.
- A role from another department is refused (`:role_mismatch`), and so is
  someone already in the department (`:already_member`).
- Removing someone from the workspace removes them from every department.

## Workspace roles from a department

Link a department to workspace roles and everyone in it, and in the departments
under it, holds them while they belong. Leaving, moving the department
elsewhere or archiving it takes them away again. On screen: the **Roles** tab
of a department.

```elixir
{:ok, _} = Dwarpal.Departments.set_roles(scope, sales.id, ["manager"])
{:ok, _} = Dwarpal.Departments.set_roles(scope, sales.id, [])   # unlink
```

These are [workspace roles](roles-and-members.html), not the job titles inside a
department. They are kept apart from a member's own roles
(`membership.inherited_roles`; `Dwarpal.Workspaces.Membership.all_roles/1` gives
both) and cannot be removed on the Members screen.

Linking needs `departments:manage` and `members:manage`, and the roles must be
within your reach; `owner` cannot be linked. The same reach is needed to add or
remove people, or to move, archive or restore a department, where that changes
who holds a role. Audit: `department.roles_linked`.

## Who reports to whom

Each member has at most one manager, another member of the same workspace. This
is separate from the department tree: a manager can sit in any department.

```elixir
{:ok, _} = Dwarpal.Departments.Reporting.set_manager(scope, user.id, manager.id)
{:ok, _} = Dwarpal.Departments.Reporting.clear_manager(scope, user.id)

Dwarpal.Departments.Reporting.manager(scope, user.id)           # {:ok, membership | nil}
Dwarpal.Departments.Reporting.direct_reports(scope, manager.id)
Dwarpal.Departments.Reporting.all_reports(scope, manager.id)    # at any depth
Dwarpal.Departments.Reporting.reporting_chain(scope, user.id)   # manager first, then theirs
```

A person cannot manage themselves (`:self_manager`), and a manager who already
reports to the person, directly or through others, is refused (`:cycle`). When
a manager leaves the workspace, the people who reported to them are left with
no manager.

## Errors

Every change returns `{:ok, value}` or `{:error, reason}`. A reason is one of:
`:forbidden`, `:not_found`, `:cycle`, `:too_deep`, `:archived`,
`:has_children`, `:role_full`, `:over_capacity`, `:not_a_member`,
`:already_member`, `:role_mismatch` or `:self_manager`. A problem with a field,
such as a name that is taken, comes back as an `Ecto.Changeset`.

## Audit

Each change is recorded with `Dwarpal.Audit` after it is saved. The events carry ids and names only:

| Action | When |
| --- | --- |
| `department.created`, `.updated`, `.moved`, `.archived`, `.restored` | the tree |
| `department_role.created`, `.updated`, `.archived`, `.restored` | roles |
| `department_member.added`, `.removed`, `.role_changed`, `.primary_changed` | people |
| `member.manager_set`, `member.manager_cleared` | reporting lines |

## Screens

- `/w/:slug/departments`: the tree, with search and an active, archived or all
  filter, and a **Reporting** tab with the manager tree.
- `/w/:slug/departments/new` and `/departments/:id/edit`: create, rename and
  move.
- `/w/:slug/departments/:id`: the people in a department, with their roles, and
  a **Roles** tab (`/departments/:id/roles`) for the roles and their limits.
- The members list gains Department and Manager columns, a department filter,
  and a "Change manager" action (for people who hold both `members:manage` and
  `departments:manage`).
- A person's own profile (`/users/settings`, the Overview tab) gains a "Your
  place in <workspace>" section for each workspace where there is something to
  show: their departments with their role in each (the primary one marked), who
  they report to, and their reporting line: everyone above them up to the top,
  and everyone below them, with nobody beside them. A long team is cut off after
  100 people and the rest counted. Someone in no department, with no manager and
  no reports sees no such section. The code is `Dwarpal.Departments.Profile`.

They are ordinary LiveViews in your app, so change them as you would any other.
The marked department parts of the members list, the routes and the sidebar sit
between `@@IF departments@@` and `@@END departments@@` comment lines in the
template Dwarpal copies from; in your app those marker lines are gone.

## Database

Four migrations add the tables: departments, department roles, department
memberships, and a `manager_membership_id` column on `dwarpal_memberships`. Every
link between them is a composite foreign key that includes `workspace_id`, so the
database itself refuses a parent, role or manager from another workspace, on top
of row-level security.

Clearing a manager when they leave uses `ON DELETE SET NULL (column)`, which
needs **Postgres 15 or later**. The migration fails on an older server, and no
other part of Dwarpal needs 15.

## Changing it

With your own copy, the usual changes are edits: another field on a
department, a different rule for who may be a manager, a department page with
your own panels. Keep the database rules (the composite keys) when you add
tables that point at departments, and keep the audit calls so changes still show
in the audit log. Fixes to the copied code in later Dwarpal releases are listed
in the changelog; apply them by hand, or compare with a fresh copy:
`mix dwarpal.gen.departments --force` in a clean branch, then `git diff`.
