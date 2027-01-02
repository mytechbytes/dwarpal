# Import and export

The list screens have an **Export** button, and the lists that can be filled
from a file also have **Import**. Each is shown only to those who hold its
permission, and the server checks it again on every download and upload.

## Which lists

| Screen | Export | Import | The screen also needs |
|---|---|---|---|
| Members | `members:export` | `members:import` | to import, `members:manage` |
| Invitations | `invitations:export` | `invitations:import` | `members:manage` |
| Departments | `departments:export` | `departments:import` | to import, `departments:manage` |
| A department's people | `department_members:export` | `department_members:import` | to import, `departments:manage` |
| Roles | `roles:export` | `roles:import` | to import, `roles:manage` and custom roles |
| Domains | `domains:export` | | `members:manage` |
| Custom domains | `custom_domains:export` | | `members:manage` |
| Apps | `apps:export` | | `apps:manage` |
| API keys (never the secret) | `api_keys:export` | | `api_keys:manage` |
| Webhooks (never the secret) | `webhooks:export` | | `webhooks:manage` |
| Audit log | `audit:export` | | `audit:read` |

The platform's screens have `platform_users:export`,
`platform_workspaces:export`, `platform_roles:export` and
`platform_audit:export`, each with the permission the screen itself needs.

## Who holds the permissions

In the default roles `owner` holds everything, and `admin` holds every export
and import permission above. A permission never shows more than the screen does:
the default `admin` has neither `departments:manage` nor `audit:read`, so cannot
import departments or export the audit log. `platform_admin` holds the
platform's; `support` holds none.

**An app with its own `roles` or `platform_roles` adds the ones it wants**,
otherwise only roles set to `:all` can export and import:

```elixir
config :dwarpal,
  roles: [
    owner: :all,
    admin: ["members:manage", "members:export", "members:import"],
    member: []
  ]
```

Custom roles can grant them too.

## Formats

A download follows the screen's search, filters and sort, and holds every
matching row (at most 10,000), not only the page shown. The formats are Excel
(`.xlsx`), CSV, PDF, and for the audit logs a text file with one line for each
event.

### PDF

PDF needs the `typst` package. `mix dwarpal.install` adds it; an existing app
adds it by hand, and without it PDF is not offered:

```elixir
{:typst, "~> 0.6"}
```

Typst draws text with the fonts of the server. A server that prints Hindi needs
a Devanagari font, such as Noto Sans Devanagari, installed or in a folder you
name:

```elixir
config :dwarpal, Dwarpal.Tabular, font_paths: ["/app/fonts"]
```

## Importing

Import reads `.csv` and `.xlsx` files of at most 2 MB and 5,000 rows. The first
row names the columns, and the drawer offers an empty file with them.

| List | Columns |
|---|---|
| Members | `email`, `name`, `roles`, `sign_in` |
| Invitations | `email`, `roles` |
| Departments | `name`, `code`, `parent` |
| A department's people | `email`, `role`, `primary`, `department` |
| Roles | `name`, `permissions` |

An import only adds. A row for something already there is reported and left as
it is, and a bad row never stops the others. A downloaded list can be edited and
imported again: its column names are the ones an import reads, in every
language.

In the members file a row with an email sends an invitation, with the limits of
bulk invitations (`invitations.max_bulk_rows`, and the rate limits). A row
without an email, or with `sign_in` set to `no`, adds someone who does not sign
in. Several roles or permissions in one cell are separated by `;`.

The same from code is `Dwarpal.DataImport.run/5`.

## Audit

Every download is recorded as `data.exported` and every import as
`data.imported`, with the list, and the number of rows.
