# Database tables

`mix dwarpal.gen.migrations` copies the migrations into your app, which then
owns them. All names start with `dwarpal_`. With `tenancy: :none` you get the
first two groups; with workspaces, everything but departments, whether or not a
feature is switched on. Oban's tables are separate.

## Accounts and sign-in

| Table | Holds |
|---|---|
| `users` | one row per person |
| `user_tokens` | browser sessions and emailed links |
| `identities` | linked outside accounts, such as Google |
| `api_tokens` | tokens that act as a user, including refresh tokens |
| `service_tokens` | tokens for your own services, tied to no user |
| `user_passkeys` | registered passkeys |
| `user_totps` | authenticator secrets and recovery codes |

## App-wide

| Table | Holds |
|---|---|
| `settings` | settings for the whole app |
| `feature_flags` | features switched globally or per workspace |
| `usage_counters` | how much of a limit is used in a period |
| `notifications` | in-app messages |
| `notification_preferences` | which kinds each user wants by email |
| `audit_events` | who did what, and when |

## Workspaces

| Table | Holds |
|---|---|
| `workspaces` | each team or organisation |
| `memberships` | who belongs where, with which roles |
| `invitations` | invitations by email |
| `workspace_roles` | roles a workspace defines |
| `workspace_slug_redirects` | old addresses after a rename |
| `workspace_apps` | apps switched on or off |
| `workspace_plans` | seats, quotas, trial and payment dates |
| `workspace_settings` | settings for one workspace |
| `workspace_domains` | verified email domains for automatic joining |
| `custom_domains` | a workspace's own web address |
| `workspace_sso` | single sign-on connection |
| `api_keys` | keys for a workspace's servers |
| `webhook_endpoints` | where events are sent |
| `webhook_deliveries` | each event sent, with its status |
| `files` | details of uploaded files |
| `file_cleanups` | deleted files still to be removed from storage |

## Departments (optional)

`departments`, `department_roles` and `department_memberships`, added by
[`mix dwarpal.gen.departments`](departments.md).
