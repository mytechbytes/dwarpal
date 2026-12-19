# Extending users and workspaces

Dwarpal owns the tables it creates (`dwarpal_users`, `dwarpal_workspaces` and
the rest). They are part of the library: a Dwarpal upgrade may add columns and
migrations to them, and its code assumes their shape. So you do not add your own
columns to them, and the `User` and `Workspace` schemas have no extension point
for fields.

There are two supported ways to keep your own data next to a user or a
workspace. Pick by how you will use the data:

| You need to… | Use |
|---|---|
| Store a few small, simple extras (a phone number, a company name, a UI preference) and read them with the user | [the `metadata` map](#the-metadata-map) |
| Query, filter, sort or index by the field; validate it in depth; keep many rows per user; relate it to your other tables | [a table of your own](#a-table-of-your-own) |

You can use both: `metadata` for loose extras now, and a table of your own for
the fields that grow up into real features.

## The `metadata` map

Every user and every workspace has a `metadata` map (`jsonb`, default `%{}`).
Dwarpal never reads it; it is yours.

### Add it to an existing app

The column arrives with two migrations. Copy them and migrate:

```bash
mix dwarpal.gen.migrations
mix ecto.migrate
```

An app on `tenancy: :none` gets only the user column; the workspace column comes
with the workspace migrations. New installs get both at install time.

### Read it

It is a plain field on the struct, so wherever you have the user or the
workspace you have the metadata:

```elixir
user.metadata["phone"]
scope.workspace.metadata["industry"]
```

### Change it

Use the two functions below. They **merge** the keys you pass into what is
stored, so you can set one key without sending the rest. A `nil` value removes
that key. Keys may be atoms or strings and are stored as strings.

```elixir
{:ok, user} = Dwarpal.Accounts.put_user_metadata(user, %{"phone" => "+91 98765 43210"})
{:ok, user} = Dwarpal.Accounts.put_user_metadata(user, %{"phone" => nil})      # removes it

{:ok, workspace} =
  Dwarpal.Workspaces.put_workspace_metadata(scope, %{"industry" => "retail", "seats_hint" => 25})
```

- `put_workspace_metadata/2` needs the `settings:edit` permission in the scope and
  returns `{:error, :forbidden}` without it. The change is written to the audit
  log as `workspace.updated` (with `changed: ["metadata"]`).
- `put_user_metadata/2` takes the user, with no permission check: *you* decide
  who may call it, for example by calling it only with `scope.user`.
- Both read the row again under a lock before merging. A stale struct cannot
  wipe out keys saved since it was loaded, and two changes made at the same time
  both survive.

### Limits and rules

- Values must encode to JSON: strings, numbers, booleans, lists and nested maps.
  Anything else (a PID, a tuple, a struct) is refused with a changeset error.
- The whole map may be 16,384 bytes once encoded (`Dwarpal.Metadata.max_bytes/0`).
  A bigger map is refused with "is too big".
- Numbers and booleans come back as stored; atoms and dates do not round-trip.
  Store dates as ISO 8601 strings.
- **Sign-up and the profile forms cannot set it.** `metadata` is not in the
  fields those forms accept, so a person cannot write to it by adding an extra
  parameter. Only your code can.
- It is part of the data exports: `export_user_data/1` has it under
  `"account" → "metadata"`, and the workspace export has it under
  `"workspace" → "metadata"`.

### What it is not for

Do not keep secrets in it: it is exported to the user, it is in every database
dump, and it is loaded with every user. Do not keep large or fast-growing data
in it. Do not use it for anything you have to query: you can reach into the
`jsonb` with `fragment/1`, but you cannot give it a type, a foreign key or a
normal index, and a table of your own does all three.

### A form that edits it

The generated screens do not show metadata, because they cannot know your
fields. Add the inputs where they belong in your own LiveView:

```elixir
def handle_event("save", %{"profile" => %{"phone" => phone}}, socket) do
  user = socket.assigns.current_scope.user

  case Dwarpal.Accounts.put_user_metadata(user, %{"phone" => phone}) do
    {:ok, _user} -> {:noreply, put_flash(socket, :info, "Saved.")}
    {:error, changeset} -> {:noreply, assign(socket, :form, to_form(changeset))}
  end
end
```

Validate your own rules (a phone format, an allowed list) before calling it:
Dwarpal only checks that the result is JSON and not too big.

## A table of your own

For anything beyond a few loose fields, give your app its own table that points
at the Dwarpal one. It is the same thing you would do next to any identity
library, and it keeps upgrades painless: Dwarpal can change its tables without
touching yours.

### 1. The migration

Put it in your app, after Dwarpal's migrations have run. Key the table by the
user, so there is one row per person:

```elixir
defmodule MyApp.Repo.Migrations.CreateProfiles do
  use Ecto.Migration

  def change do
    create table(:profiles, primary_key: false) do
      add :user_id,
          references(:dwarpal_users, type: :binary_id, on_delete: :delete_all),
          primary_key: true

      add :phone, :string
      add :company, :string
      add :job_title, :string
      add :marketing_opt_in, :boolean, null: false, default: false

      timestamps(type: :utc_datetime)
    end

    create index(:profiles, [:company])
  end
end
```

`on_delete: :delete_all` removes the row when Dwarpal purges the account, so you
do not leave data behind.

### 2. The schema

```elixir
defmodule MyApp.Accounts.Profile do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:user_id, :binary_id, autogenerate: false}
  schema "profiles" do
    field :phone, :string
    field :company, :string
    field :job_title, :string
    field :marketing_opt_in, :boolean, default: false
    timestamps(type: :utc_datetime)
  end

  def changeset(profile, attrs) do
    profile
    |> cast(attrs, [:phone, :company, :job_title, :marketing_opt_in])
    |> validate_length(:company, max: 120)
    |> validate_format(:phone, ~r/^\+?[0-9 ()-]{6,20}$/)
  end
end
```

The Dwarpal `User` struct has no association to your schema, so look the row up
by the user's id.

### 3. A context

```elixir
defmodule MyApp.Accounts do
  alias MyApp.{Repo, Accounts.Profile}

  # One row per user, made the first time it is needed.
  def get_or_create_profile(%{id: user_id}) do
    Repo.insert!(%Profile{user_id: user_id}, on_conflict: :nothing)
    Repo.get!(Profile, user_id)
  end

  def change_profile(profile, attrs \\ %{}), do: Profile.changeset(profile, attrs)

  def update_profile(profile, attrs), do: profile |> Profile.changeset(attrs) |> Repo.update()
end
```

There is deliberately no "user registered" callback to hook into. Making the row
**when it is first needed** (as above) is simple and cannot get out of step. If
you would rather make it at sign-up, call your own function from the place you
already handle new users, such as your `registration` LiveView after
`Dwarpal.Accounts.register_user/1` returns `{:ok, user}`, or from the first
authenticated request.

### 4. Show it to the user

Add a page or a section of your settings page that edits the profile with your
own form. Take the user from the scope, so a person edits only their own row:

```elixir
def mount(_params, _session, socket) do
  profile = MyApp.Accounts.get_or_create_profile(socket.assigns.current_scope.user)
  {:ok, assign(socket, :form, to_form(MyApp.Accounts.change_profile(profile)))}
end
```

Put the route inside the same `live_session` that requires sign-in
(`{Dwarpal.Auth.LiveHooks, :require_authenticated}`), so it is only reachable
with a session.

### 5. Join the Dwarpal lifecycle

Implement `Dwarpal.Callbacks` so your data follows the person through export and
deletion, which Dwarpal runs for you:

```elixir
defmodule MyApp.DwarpalCallbacks do
  @behaviour Dwarpal.Callbacks

  @impl true
  def export_user_data(user) do
    case MyApp.Repo.get(MyApp.Accounts.Profile, user.id) do
      nil -> %{}
      p -> %{"profile" => %{"phone" => p.phone, "company" => p.company}}
    end
  end

  @impl true
  def delete_user_data(user) do
    # The foreign key already removes the profile; clean up anything it does not.
    MyApp.Documents.delete_for(user)
    :ok
  end
end
```

```elixir
# config/config.exs
config :dwarpal, callbacks: MyApp.DwarpalCallbacks
```

What Dwarpal does with them:

| Callback | When it runs | Use it to |
|---|---|---|
| `export_user_data/1` | the person downloads their data | add your tables to the export, under `"app"` |
| `delete_user_data/1` | an account is purged after its grace window | remove what the foreign key does not. Return `{:error, _}` to stop the purge and retry on the next run |
| `workspace_created/1` | a workspace is made | seed per-workspace rows |
| `member_joined/2`, `member_removed/2` | someone joins or leaves a workspace | keep per-membership data, such as a seat in your billing |
| `export_workspace_data/1`, `delete_workspace_data/1` | workspace export and purge | the same, for workspace data |

All callbacks are optional. Implement the ones you need.

### Extending a workspace

The same pattern, keyed by `workspace_id`:

```elixir
create table(:workspace_profiles, primary_key: false) do
  add :workspace_id,
      references(:dwarpal_workspaces, type: :binary_id, on_delete: :delete_all),
      primary_key: true

  add :billing_email, :string
  add :tax_id, :string
  timestamps(type: :utc_datetime)
end
```

Read the current workspace from the scope (`scope.workspace.id`) and never from
a request parameter, so one tenant cannot reach another's row. A table that
holds **many rows per workspace** is tenant data: follow
[the workspaces guide](workspaces.html#keeping-tenant-data-apart) (filters with
`Dwarpal.Query`, and row-level security with `Dwarpal.Tenant`) so a forgotten
filter cannot leak across tenants.

### Extending a membership

A person's role in a workspace is stored on the membership, and Dwarpal controls
it. If you need per-member data (a title, a cost centre, a preference), key your
table by both ids and clean it up in `member_removed/2`:

```elixir
create table(:member_details, primary_key: false) do
  add :workspace_id, references(:dwarpal_workspaces, type: :binary_id, on_delete: :delete_all), primary_key: true
  add :user_id, references(:dwarpal_users, type: :binary_id, on_delete: :delete_all), primary_key: true
  add :title, :string
end
```

## Adding your own permissions and roles

Dwarpal's permissions are strings such as `"invoice:create"`. You add your own
without touching the library; they sit beside the built-in ones.

```elixir
config :dwarpal,
  roles: [
    owner: :all,
    admin: ["invoice:create", "invoice:read", "members:manage", "settings:edit"],
    accountant: ["invoice:read", "invoice:export"]
  ]
```

Then check them where you act, with `Dwarpal.Scope.permitted?/2` or the
`{Dwarpal.Auth.LiveHooks, {:require_permission, "invoice:read"}}` hook. See
[roles and members](roles-and-members.html).

## Changing the screens

The sign-in, sign-up and settings screens are generated into your app
(`mix dwarpal.gen.ui`), so you can add a field to the sign-up form or a section
to the settings page by editing your own copy. Dwarpal's own changesets accept
only the fields they define, so for a new field on the sign-up form, save it
yourself after `register_user/1` succeeds:

```elixir
with {:ok, user} <- Dwarpal.Accounts.register_user(params),
     {:ok, _} <- Dwarpal.Accounts.put_user_metadata(user, %{"company" => params["company"]}) do
  {:ok, user}
end
```

Re-running the generator later shows a diff of anything you changed and asks
before overwriting, so your edits survive upgrades. See
[screens and translations](screens-and-translations.html).

## Checklist

- Small extras that travel with the user: `put_user_metadata/2` or
  `put_workspace_metadata/2`.
- Anything you query, validate or relate: your own table, keyed by `user_id` or
  `workspace_id`, with `on_delete: :delete_all`.
- Join export and deletion through `Dwarpal.Callbacks`.
- Never alter a Dwarpal table in your own migration.
- Read the user and workspace from the scope, never from a request parameter.
