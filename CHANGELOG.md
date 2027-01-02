# Changelog

All notable changes are listed here. Dwarpal follows
[semantic versioning](https://semver.org). Anything you must do when upgrading
is under **Upgrade notes**.

## 4.5.1 (2027-01-02)

### Security

- The platform's downloads (`/admin/export/:list`) now require two-factor where
  a platform role does. Before, an operator who had not set it up could still
  download the users, workspaces, platform staff and audit log.
- Starting to view the app as someone else now requires it too.

### Added

- `Dwarpal.Workspaces.Plugs.require_platform_two_factor/2`, for your own
  controllers that check platform permissions themselves.

### Upgrade notes

- **Coming from 4.4.0 or earlier with your own `roles` or `platform_roles`?**
  Since 4.4.1, downloading the audit log needs `audit:export` as well as
  `audit:read`, and gives a 403 without it. Add it, and the other export and
  import permissions, to the roles that should have them.
- If you copied the screens into your app, your controllers do not change with
  the package. Add these lines to your `ExportController`:

      import Dwarpal.Workspaces.Plugs, only: [require_platform_two_factor: 2]

      plug :require_platform_two_factor

  and these to your `ImpersonationController`, above `plug(:require_recent_auth, ...)`:

      import Dwarpal.Workspaces.Plugs, only: [require_platform_two_factor: 2]

      plug :require_platform_two_factor when action == :create

## 4.5.0 (2027-01-02)

### Added

- Guides for [notifications](guides/notifications.md), [emails](guides/emails.md),
  [background jobs](guides/background-jobs.md) and
  [events and telemetry](guides/events.md).

### Fixed

- A page already open now follows changes to custom roles. A member who loses a
  permission because their custom role was changed or deleted is sent away at
  once, not at the next page load. A LiveView no longer receives
  `{:dwarpal, :roles_changed, _}` from a page's own workspace.
- An operator viewing as someone else stays marked as such when an open page
  reloads the scope, after a change to the member's roles, the workspace's apps
  or its custom roles. Before, the page forgot, and stopped refusing what is not
  available while viewing as someone else.
- A page left open no longer goes on viewing as someone else after
  `impersonation.ttl_seconds`. It is reloaded, and the operator is themselves
  again. With `pubsub` set, the same happens when they stop viewing in another
  tab, or lose the permission to view as others.
- Turning `impersonation.enabled` off now ends the views already running, not
  only stops new ones. Open pages follow when `pubsub` is set.

## 4.4.2 (2027-01-02)

### Added

- Social media links (X, LinkedIn, Facebook, Instagram, YouTube and GitHub) in
  the footer of the screens, the sign-in pages and emails. Set them on the
  General screen or with `config :dwarpal, social: [...]`; a workspace can set
  its own. Nothing is shown until a link is added. See the
  [settings guide](guides/settings.md#social-media-links).
- `Dwarpal.SocialLinks`.

### Upgrade notes

- If you replaced or copied the app shell, the General screen or the workspace
  settings screen, compare them with the new ones.

## 4.4.1 (2027-01-02)

### Added

- Export on the list screens, workspace and platform: Excel, CSV and PDF, and
  text for the audit logs. Import of members, invitations, departments, the
  people of a department and custom roles from CSV or Excel, with a report of
  each row that failed. See the [import and export guide](guides/import-export.md).
- A permission for each list's export and import, such as `members:export` and
  `members:import`, held by `owner`, `admin` and `platform_admin` by default.
- `Dwarpal.DataTransfer`, `Dwarpal.DataImport` and `Dwarpal.Tabular`.

### Changed

- Downloading the audit log, from the screen or with `Dwarpal.Audit.export_csv/2`,
  needs `audit:export` as well as `audit:read`.

### Upgrade notes

- **If you set your own `roles` or `platform_roles`**, add the export and import
  permissions to the roles that should have them. Until then only roles set to
  `:all` can export or import.
- For PDF downloads add `{:typst, "~> 0.6"}` to your dependencies.
- If you replaced screens or copied them, compare them with the new ones, and
  add the two routes `get("/export/:list", ...)` to a copied router.

## 4.4.0 (2027-01-02)

### Added

- Lists on the team and platform screens can be sorted by their column headings.
- API keys, webhooks, users, workspaces and platform staff are shown as tables,
  and API keys, webhooks and platform staff can be searched.
- `ListParams.sort_rows/3`, and `sort` and `sort_path` on the table component.

## 4.3.0 (2027-01-01)

### Fixed

- With workspaces on subdomains, signing in through Google, Microsoft, single
  sign-on or an emailed link from one ended on the main host, and so on the
  workspace list. It now returns to the subdomain.

### Added

- `Dwarpal.Workspaces.Resolver.Hosts`: workspaces on subdomains and on their own
  verified domains, with links that use the domain.
- `Dwarpal.Workspaces.CustomDomains.allowed_origin?/1` for the endpoint's
  `check_origin`, `primary_host/1` and `mark_live/1`.
- A `live_at` column on custom domains. **Run `mix dwarpal.gen.migrations`**,
  then migrate.

## 4.2.0 (2027-01-01)

### Added

- Workspaces can be served on subdomains without `/w/:slug`:
  `dwarpal_routes(workspace_path: "/")`, `workspace: [dashboard_path: ...]`, and
  `Resolver.Subdomain` now has an `origin/1`.
- `Dwarpal.Workspaces.LegacyPaths` redirects the old `/w/:slug` addresses.

### Fixed

- Screens copied by `mix dwarpal.gen.ui` from 4.1.0 called a private module of
  the package's screens. Copy them again.
- The router copied by `mix dwarpal.gen.ui` named `EnableSignInController` and
  `RoleSwitchController`, which were not copied.
- A copied two-factor screen kept the last attempt's error after a code was
  accepted.

### Changed

- Reserved subdomains cannot be used as a workspace's URL name.
- `Workspaces.landing_path/1` gives a full address when workspaces have hosts of
  their own.

### Upgrade notes

- An app already on `Resolver.Subdomain` with `dwarpal_routes()` no longer
  compiles: its workspace pages were under `/w/:slug` while its links were not.
  Pass `workspace_path: "/"`.

## 4.1.0 (2027-01-01)

### Added

- `Dwarpal.Workspaces.url/2` gives the full address of a workspace's page, and
  `Dwarpal.Workspaces.link/2` a link that works from another host.
- A resolver can define `origin/1` to serve each workspace on its own host.
  Dwarpal's workspace list, new-workspace and settings screens, invitations,
  renamed-slug redirects and notification links then go to that host. Without
  it nothing changes.

## 4.0.0 (2026-12-28)

### Added

- Storage adapters can hand a browser a link to upload to
  (`signed_upload_url/2`), give an object's size without reading it (`size/2`)
  and save one to a file without holding it in memory (`download/3`). Custom
  adapters need not implement them.
- `signed_url/2` takes `:filename`, the name the download is saved under.
- The S3 adapter takes `:bucket` to use another bucket.
- Screens show times in the person's saved time zone (`local_time/1`), or the
  workspace's when they have not chosen their own.
- `role_switching: true` lets someone with several roles work in one at a time,
  picked in the top bar.
- A department can be linked to workspace roles, which everyone in it and under
  it holds while they belong (`Dwarpal.Departments.set_roles/3`).
- People who do not sign in: add them by name, turn sign-in on later by email,
  and switch a member's access to one workspace off and on.

### Fixed

- Signing in with a passkey crashed with a server error.
- With row-level security on, each sign-in after joining a workspace by email
  domain logged an error and dropped a database connection.
- Signing back in did not cancel a pending account deletion.
- A platform operator could suspend their own account.
- The bulk invitation panel closed on sending, hiding which rows failed.
- An error message stayed on screen after a later action succeeded.
- Time zones that do not exist, such as `Mars/Olympus`, were accepted.
- Someone locked out of two-factor was returned to sign in with no reason given.
- Admins were offered actions on an owner's row that were always refused.

### Upgrade notes

- **Run the new migrations**: `mix dwarpal.gen.migrations` (add `--departments`
  if you use departments), then `mix ecto.migrate`.
- **`user.email` can now be `nil`**, for people added without an account to sign
  in to. Code of yours that shows or mails members should use
  `Dwarpal.Accounts.User.label/1` or check `User.can_sign_in?/1`.
- A time zone left at the app's default is cleared, so those people now see
  their workspace's time zone. `user.time_zone` can be `nil`; use
  `Dwarpal.TimeZones.for_scope/1`.
- `membership.roles` holds a member's own roles only. Use
  `Membership.all_roles/1` to include those from departments, and
  `Dwarpal.Scope.has_role?/2` rather than reading the membership.
- Saving a time zone now needs a name Postgres knows. Values already stored are
  left alone and read as UTC if unknown.
- The times need the package's LiveView hooks in `app.js`
  (`phoenix-colocated/dwarpal`); without them they stay in UTC.
- If you copied screens, take the new ones for these fixes
  (`mix dwarpal.gen.ui` shows the difference). Copy `ui_components.ex` too: the
  screens use `local_time/1`. A copied screen does not clear an old error by
  itself; call `clear_flash(socket, :error)` where an action succeeds.
- `Dwarpal.Web.WorkspaceLive.Audit.filters/1` is now `filters/2` and takes the
  viewer's time zone.

## 3.0.1 (2026-12-27)

### Fixed

- Registering with a password crashed when the confirmation email could not be
  sent. The account is kept, and the person is asked to request the email again.

### Upgrade notes

- A copied `user_live/registration.ex` has the same crash: take the new one
  (`mix dwarpal.gen.ui` shows the difference).

## 3.0.0 (2026-12-27)

Departments, the screens and the admin area now come from the package, so
upgrades bring their fixes. Read the upgrade notes below before you update.

### Security

- While an operator views the app as someone else, nothing that changes how
  that person signs in works: password, email, two-factor, passkeys, API
  tokens, linked providers and account deletion are refused, with
  re-authentication on or off.
- Five wrong two-factor codes (`lockout.max_attempts`) lock the second factor
  for `lockout.duration_minutes`, drop the waiting sign-in and write
  `user.two_factor_locked` to the audit log.
- An authenticator code works once.
- Email domains and custom domains are filtered by workspace in the query as
  well as by row-level security, and a database role that skips row security
  is warned about in the log.
- Suspending a user or resetting their sign-in closes their open pages.
- Changing or deleting a custom role takes every permission the role holds.
- A new password or a new two-factor setup forgets remembered devices. A
  recovery code and a passkey sign-in token each work once.
- The audit CSV keeps a cell that reads as a spreadsheet formula as text.
- A workspace can lower the bulk invite row cap but not raise it, and each
  person invited counts against a new `bulk_invite` limit (200 an hour).
- Single sign-on calls public `https` addresses only. An SSO session opens its
  own workspace only, unless SSO is enforced for the person, and a connection
  can require Dwarpal's two-factor. Verified domains are checked daily and
  unverified after seven days without their DNS record.
- Signed API requests can cover the method, path and query (`v2=`,
  `Dwarpal.ApiKeys.sign/5`).
- A token limited to scopes is refused on a route that names none.

### Added

- `Dwarpal.Plug.ClientIP` finds the visitor's address behind proxies, and
  `Dwarpal.Auth.client_ip/1` takes a LiveView socket.
- `Dwarpal.Webhooks.Address.safe_url?/1` checks that an address is public.
- `mix dwarpal.install` turns re-authentication on for new installs and leaves
  the client address plug in the endpoint, commented out.
- Feature switches: translated names (`{Module, :function, args}`),
  `require_feature` with `redirect:` and `message:`, and
  `feature_workspace_permission`.
- `Dwarpal.Components.plan_status_banner/1`, `plans: [enabled: false]` and
  `plans: [max_extension_days:]`.
- A workspace inbox at `/w/:slug/notifications`, and a `path:` builder per
  notification kind.
- `Dwarpal.ApiKeys.authenticate/1`, `scope/2` and `update/3`.
- Your own runtime settings (`config :dwarpal, settings:`), with `:string` and
  `:url` types, and `custom_roles.enabled` as a runtime setting.
- A guide to importing trials, notifications and feature switches.
- Departments as a package feature (`Dwarpal.Departments`), switched on with
  `config :dwarpal, departments: [enabled: true]`, on the same tables.
  `mix dwarpal.gen.departments` still copies the code for apps that change it.
- Screens and controllers served by the package: `import Dwarpal.Web.Router`
  and `dwarpal_routes()`. Name your own screen in place of one with
  `dwarpal_routes(screens: [workspace_members: MyAppWeb.MembersLive])`, and your
  page frame with `config :dwarpal, web: [layouts: MyAppWeb.Layouts]`.
- `mix dwarpal.doctor` (`Dwarpal.Doctor`) checks migrations, the database role,
  row security, the encryption key, the client address and the mailer.
- Encryption key rotation: `previous_encryption_keys:` keeps old keys readable
  and `mix dwarpal.encryption.rotate` moves secrets to the current one.
- `tokens: [passkey_login_ttl_seconds:, two_factor_ttl_seconds:]`.
- `mix dwarpal.gen.ui --dry-run` shows what would change and writes nothing.
- `config :dwarpal, brand: [primary:, secondary:, accent:, tertiary:, logo:]`:
  four colours over the theme's, `dark: [...]` for the dark theme, and a logo
  for emails.
- The sign-in pages have the theme switcher.
- The admin area's header line and icon use the accent colour.
- Emails have an HTML part, made from the text (`email: [html: false]` for text
  only).
- `Dwarpal.Web.ErrorHTML`: error pages in the primary colour and the person's
  language. New installs use it.
- `mix dwarpal.eject` copies one screen into an app and routes to the copy.
- `config :dwarpal, web: [on_mount: [...]]` runs your own checks on each of the
  package's LiveView screens.
- New installs copy no screens. `mix dwarpal.install` wires the router, styles
  and hooks to the package's; `--copy-ui` copies as before. `mix
  dwarpal.gen.ui --only assets` copies the theme, fonts and logos.
- The component set served by the package: `use Dwarpal.Web`, with
  `Dwarpal.Web.CoreComponents` and `Dwarpal.Web.UIComponents`. Words come with
  it, in English and Hindi (`config :dwarpal, web: [gettext:]` for your own).
  `gen.ui` still copies the components for apps that keep their own.
- An admin area with its own frame and menu: overview, users, workspaces
  (create, detail, add an owner), roles, general, social, security, email
  (preview and test send), features and audit log.
- `components/app_shell.ex`: one frame behind the app and admin layouts and a
  signed-out one.
- Your own menu entries (`menu: [admin:, workspace:]`), a flat menu
  (`menu: [style: :flat]`), admin screens in the app's frame
  (`admin: [layout: :app]`) and admin routes moved or left out
  (`admin: [path:]`).
- Announcements to everyone or one workspace (`Dwarpal.Announcements`) and site
  details (`Dwarpal.Site`, `config :dwarpal, site:`).
- `Dwarpal.Admin`: `stats/1`, `get_workspace/2`, `list_workspace_members/2`,
  `create_workspace/3`, `add_owner/3`, `put_setting/3`, `send_test_email/2`,
  `list_staff/1`, `grant_role/3`, `revoke_role/3`, `path/1`.
- `Dwarpal.Email.Templates.kinds/0` and `preview/2`.
- `Dwarpal.Platform.grant/3` and `revoke/3` are audited as
  `platform_role.granted` and `platform_role.revoked`.

### Changed

- The generated workspace menu shows Domains and Custom domains to those with
  `members:manage`, and only when they are switched on. Phones get a Workspaces
  link in the side menu.
- A custom email templates module with no clause for a kind sends the built-in
  wording and logs a warning.
- `Dwarpal.Admin.change_plan/3` can return `{:error, :disabled}` or
  `{:error, :too_many_days}`.
- The generated layout takes a `:banner` slot, shown in place of the plan
  banner.

### Fixed

- The notifications inbox crashed once it had more than one page.

### Upgrade notes

- **New migration.** Run `mix dwarpal.gen.migrations`, then `mix ecto.migrate`,
  before the new code serves requests.
- Tests that enrol in two-factor and then sign in with the same code now fail.
  Clear `last_step` on `Dwarpal.Accounts.UserTotp` after enrolling, or use the
  next code.
- `current_scope.user` has a `credential_lock` (`:impersonation` or `:sso`)
  when the session may not change how the person signs in. Code of your own that
  changes a credential should refuse it, and code that calls the functions above
  must not reload the user first.
- **Scoped API tokens.** Name the scope on each route a limited token may use,
  on the route (`private: %{dwarpal_scope: "reports:read"}`) or on the plug
  (`plug :require_authenticated_api, scope: "reports:read"`). `:any` or
  `any_token: true` lets every token in; add it to the generated `/api/me`
  route. A later `require_scope/2` alone no longer lets a limited token
  through. `api_tokens: [strict_scopes: false]` restores the old behaviour.
- **Signed API keys.** The old `sha256=` signature still works. Move callers to
  `v2=`, then set `api_keys: [accept_legacy_signatures: false]`.
- **SSO screens.** Screens already in your app are not changed. Take the new
  `sso_controller.ex` (without it "trust the provider's two-factor" has no
  effect), `workspace_live/sso.ex` and `user_session_controller.ex` (passkey
  token used once): `mix dwarpal.gen.ui` shows the differences.
- A verified domain whose DNS record is gone is unverified after seven days of
  the daily maintenance.
- Client address: for LiveView screens already in your app, pass
  `Dwarpal.Auth.client_ip(socket)` and add `:x_headers` to `connect_info`.
- A copied `user_live/notifications.ex` has the inbox crash above: in its
  `list_footer`, give the page path `&1`, not `&1.page`.
- Turn re-authentication on with `reauth: [enabled: true]`.
- For the workspace inbox in an app you already have, add
  `live("/notifications", UserLive.Notifications, :workspace)` to the workspace
  routes and take the new `user_live/notifications.ex`.
- Translated feature names need the new `admin_live/features.ex`, which reads
  them with `Dwarpal.Features.name/1`.
- **Emails.** Messages now carry HTML as well as text, including those from a
  templates module of yours that returns only text. Set `email: [html: false]`
  to keep text only.
- **Screens.** Your copied screens and router keep working. To move to the
  package's, delete them, import `Dwarpal.Web.Router`, use `Dwarpal.Web` for
  the components and set `web: [gettext:, layouts:]`.
- **Departments.** Your copy keeps working. To move to the package's, switch
  them on in config, delete `lib/my_app/departments*` and take the new screens.
  The data stays as it is. A `max_depth` set for your copy becomes
  `config :dwarpal, Dwarpal.Departments, max_depth:`.
- **Components.** Copies you have keep working. If you take the new
  `core_components.ex` or `ui_components.ex`, take the new translations with
  them, or move to `use Dwarpal.Web` (see the screens and translations guide)
  and delete your two files.
- **Admin screens.** To get them in an app you have, run `mix dwarpal.gen.ui`,
  take `components/layouts.ex` (`mix dwarpal.gen.layout`) and
  `components/ui_components.ex`, and add the new admin routes to your
  `dwarpal_router.ex`. Keep the old layout and router and nothing changes.
  Platform permissions used: `platform_settings:manage`,
  `platform_roles:manage`, `platform_audit:read`, `platform_workspaces:manage`;
  `platform_admin` holds them all.

## 2.3.1 (2026-12-26)

### Changed

- The README and the package page link to the website,
  <https://dwarpal.mytechbytes.in>. No code changes.

## 2.3.0 (2026-12-26)

### Added

- Guides: a tutorial, the sample apps, API keys, webhooks, database tables and
  troubleshooting.

### Changed

- **New look for the generated screens:** cooler neutral colours, a light
  sidebar, rounder corners, plainer table headings and a doorway motif on the
  sign-in panel. Screens already in your app do not change; to take the new
  design, run `mix dwarpal.gen.ui --only screens,components` and review the
  diff.

### Upgrade notes

- No new migrations and no configuration changes.

## 2.2.0 (2026-12-26)

### Added

- **Required two-factor** for a workspace's members or chosen roles, with a
  grace period, and optionally for every platform role.
- **Re-authentication** before sensitive actions (`Dwarpal.Reauth`), off until
  `reauth: [enabled: true]`.
- **Refresh-token reuse detection.** A used refresh token presented again
  revokes every token of that sign-in, writes `api_token.reuse_detected` and
  tells the user. Tokens issued before the upgrade keep working.
- **Webhooks.** `Dwarpal.Webhooks` sends signed events to addresses a workspace
  registers, with retries through Oban, secret rotation and a management screen.
  Off until `webhooks: [events: [...]]` is set.
- **Workspace API keys.** `Dwarpal.ApiKeys`: bearer or signed keys scoped to a
  workspace and to chosen permissions, rate limited, with a management screen.
  Off until `api_keys: [scopes: [...]]` is set.

### Upgrade notes

- The default `admin` role now includes `webhooks:manage` and `api_keys:manage`. If you set `roles:`
  yourself, add it to the roles that should manage webhooks.

- Run `mix dwarpal.gen.migrations` and `mix ecto.migrate`, then
  `mix dwarpal.gen.ui` for the new screens and guards. If you have edited the
  screens, copy the `on_mount` guards from the new ones.
- `Dwarpal.TwoFactor.disable/1` and `Dwarpal.Passkeys.delete/2` can now return
  `{:error, :required}`.

## 2.1.0 (2026-12-26)

### Added

- **Daily cleanup.** `Dwarpal.Maintenance` purges due accounts, workspaces and
  files, deletes expired tokens and sessions, and prunes the audit log when
  `maintenance: [audit_retention_days: n]` is set. Run it with
  `Dwarpal.Maintenance.Worker` (Oban) or `Dwarpal.Maintenance.Scheduler`.
  Nothing runs until you schedule it.
- **Notifications.** `Dwarpal.Notifications` keeps in-app notifications and
  emails the kinds you choose, in the recipient's language, with a header bell, a
  list and per-person email choices. Off until `notifications: [kinds: [...]]` is
  set.
- **Feature flags.** `Dwarpal.Features`, declared with `features: [...]`,
  switched globally or per workspace at `/admin/features` by operators holding
  `platform_features:manage`, with a plug, a LiveView hook and a `feature.changed`
  audit event.
- **Trials and plan status.** A workspace plan can be on trial, active or
  expired, with a trial for new workspaces, read-only or default-limit expiry,
  operator controls, a banner and reminders to owners. A workspace with no plan
  row stays unlimited.
- **Usage counters.** `Dwarpal.Usage` counts against a limit atomically, per
  day, month or for good, for a workspace, a user or any key.

### Upgrade notes

- Run `mix dwarpal.gen.migrations` and `mix ecto.migrate`.
- For the bell and screens, re-run `mix dwarpal.gen.ui`. If you have edited the
  layout, add the bell yourself from the new `layouts.ex`.

## 2.0.1 (2026-12-26)

A security release for apps with API tokens on. No migrations.

### Security

- A suspended account, or one waiting to be deleted, is refused on the API too:
  personal, access and refresh tokens all stop working.
- Suspending a user, resetting their sign-in, and changing or resetting a
  password delete their refresh tokens. The two resets also revoke personal
  tokens, with an `api_token.revoked` audit event for each.
- `POST /api/tokens` now signs in through `Accounts.authenticate/3`, so the rate
  limit, lockout, suspension and enforced single sign-on apply to it.

### Changed

- A warning is logged at boot when `identity: [mode: :shared]` or a non-default
  `auth: [transports: ...]` is set, as neither has any effect yet.

### Upgrade notes

- **Updating the package does not fix `POST /api/tokens`.** The token controller
  is code in your app. Re-run `mix dwarpal.gen.ui` and accept the new
  `user_api_token_controller.ex`, or edit yours to call
  `Dwarpal.Accounts.authenticate/3` with `ip: Dwarpal.Auth.client_ip(conn)`.
- The endpoint can now answer `429` with a `retry-after` header.
- Where the captcha check is required for sign-in, the endpoint refuses, as it
  has no way to answer it.
- After a password reset, scripts that use a personal token need a new one.

## 2.0.0 (2026-12-19)

### Added

- **Profile photo upload.** The profile page opens a cropper (drag, zoom, square
  crop with a round preview) and stores a 256 x 256 JPEG through
  `Dwarpal.Storage`; a web address still works. New `Dwarpal.Avatars`, and
  `update_user_profile/2` keeps an uploaded photo when the address is left empty
  and deletes its file when it is replaced. Generated apps get an
  `AvatarController` and a public `/avatars/:user_id/:name` route; add
  `/priv/dwarpal_storage/` to `.gitignore`. Re-run `mix dwarpal.gen.ui` to get it.
- **Departments, as source you own.** A workspace can organise its people into a
  tree of departments, give each department its own roles (each with an optional
  limit on how many people hold it) and give each person one manager. It is not a
  library feature: `mix dwarpal.gen.departments` copies it into your app under
  your own names (`MyApp.Departments`, `.Roles`, `.Members`, `.Reporting`), with
  its migrations, screens and tests, and you change it freely. Dwarpal upgrades
  never touch it. Departments are archived, not deleted.
  - Screens (workspaces only): `/w/:slug/departments` with a Departments tab and
    a Reporting tab, a department page with its people and roles, and a form to
    create, rename and move. The members list gains Department and Manager
    columns, a department filter and a "Change manager" action. English and
    Hindi.
  - A person's profile shows, per workspace, their departments and roles, their
    manager and their reporting line (everyone above them and everyone below).
  - The database refuses a parent, role or manager from another workspace
    (composite foreign keys that include `workspace_id`).
  - Audit events: `department.*`, `department_role.*`, `department_member.*`,
    `member.manager_set` and `member.manager_cleared`.
- **The installer asks what your app needs.** At a terminal, `mix dwarpal.install`
  asks whether you need tenants (no, and it asks nothing about them), then shared
  or personal workspaces, then, for shared workspaces, whether to add departments.
  `--departments` and `--no-departments` answer for you. It also adds Igniter to
  your dev dependencies when it is missing.
- A re-run of the installer, or of `mix dwarpal.gen.departments`, creates only the
  files that are missing and never replaces one you have.
- The page body in the generated layout is wider: `max-w-8xl` instead of
  `max-w-5xl`, with a `--container-8xl: 88rem` token in `theme.css`.
- The installer's layout and home page questions now default to No.

### Fixed

- **The installer adds a mailer when the app has none.** An app made with
  `mix phx.new --no-mailer` had `mailer` pointing at a module that did not exist
  and crashed on boot. The installer now creates `MyApp.Mailer` with the local
  Swoosh adapter and says so; an existing mailer is left alone.

### Upgrade notes

- Nothing changes for an app that does not add departments.
- To add departments: Postgres 15 or later is required (a leaving manager is
  cleared with `ON DELETE SET NULL (column)`). Run `mix dwarpal.gen.departments`
  and `mix ecto.migrate`. One migration adds a unique index and a nullable column
  to `dwarpal_memberships`, which locks that table for writes while the index
  builds. Give the roles that manage departments `departments:manage`. See the
  [departments guide](guides/departments.md).

## 1.1.2 (2026-12-19)

### Fixed

- **A failed settings reload no longer crashes the settings cache.** When another
  node announces a settings change the cache reloads from the database. If that
  read failed (a dropped connection, say), the cache process crashed and
  restarted. It now logs a warning, keeps what it has and reloads on the next
  change.

## 1.1.1 (2026-12-19)

### Fixed

- **Invitations scrolled sideways on a phone.** A hidden "Actions" label in the
  table header stuck out of the table's card and widened the page. The table card
  now contains it, the status moves under the email on a phone, and the row
  actions (Resend, Revoke) are one "⋯" menu there, like the members list. The
  accessibility check now fails any list page that scrolls sideways on a phone.

### Added

- **Dwarpal's logo in the screens.** The brand panel, the sidebar and the page
  headers show `priv/static/images/logo.webp` and `logo-mark.webp`. They are
  copied only when missing, so your own logo replaces them for good.
- **A short introduction home page.** `mix dwarpal.install` adds one when your
  app has no home page template, and asks before replacing Phoenix's default
  home page (`--home` / `--no-home`). A home page you wrote is never touched.
- **`mix dwarpal.gen.layout`**: replaces your application layout with the one
  the screens are designed for (sidebar, header, theme toggle). The installer
  asks first (`--layout` / `--no-layout`). The account, workspace and admin
  screens use that layout; sign-in, register, forgot password, reset password,
  confirm email and the two-factor code stay standalone pages. The menu follows
  your tenancy mode.

### Upgrade notes

- Nothing is replaced without asking. To get the logo and the new invitations
  table run `mix dwarpal.gen.ui`; for the layout, `mix dwarpal.gen.layout`.

## 1.1.0 (2026-12-19)

### Added

- **`metadata` on users and workspaces.** A free-form map (`jsonb`, default `%{}`)
  for your app's own small fields. Change it with
  `Dwarpal.Accounts.put_user_metadata/2` and
  `Dwarpal.Workspaces.put_workspace_metadata/2` (needs `settings:edit`): both
  merge keys, remove a key set to `nil`, require JSON-encodable values within
  16 KB, and lock the row so concurrent changes both survive. Sign-up and the
  profile forms cannot set it. It is part of the user and workspace exports.
- **New guides:** *Extending users and workspaces* (the metadata map, and the
  pattern of a table of your own keyed by `user_id` or `workspace_id`, with a
  worked example), a *Feature reference* with one section per feature, and a
  *Mix tasks* reference.

### Upgrade notes

- Two new migrations add the `metadata` columns. Run `mix dwarpal.gen.migrations`
  then `mix ecto.migrate`. They are additive and safe on a live table (a column
  with a constant default).

## 1.0.2 (2026-12-19)

### Fixed

- **No sign that you were impersonating someone.** The guide said `mix dwarpal.install`
  adds the impersonation banner to your layout, but it did not, so an operator
  viewing the app as another user saw no banner and no Stop button. The installer
  now puts `<Dwarpal.Components.impersonation_banner current_scope={@current_scope} />`
  at the top of `Layouts.app/1` (skipped if it is already there or the layout is
  not Phoenix's). On an existing app, add that line yourself.

## 1.0.1 (2026-12-19)

### Fixed

- **New apps had the wrong colours.** `mix dwarpal.install` now patches
  `assets/css/app.css`: it removes Phoenix's daisyUI `@plugin` blocks and adds
  `@import "./theme.css";` after the Tailwind import. Before, the screens showed
  daisyUI's orange theme and a blank brand panel until you made that edit by
  hand. The step is also in the install guides for the no-Igniter route.
- **The install guides** say that `mix igniter.install` needs the `igniter_new`
  archive (`mix archive.install hex igniter_new`), and give a route that needs
  no archive.
- **The accessibility check in CI** failed because its seed had no members to
  act on. The seed adds 25.

## 1.0.0 (2026-12-19)

The first stable release. From here the public API (the `Dwarpal` modules, the
`config :dwarpal` keys, the generated migrations and the `mix dwarpal.*` tasks)
changes only in a way semantic versioning allows. If you are coming from 0.2 or
earlier, read **Upgrade notes** below before you update.

### Changed

- **Inter is bundled.** `mix dwarpal.gen.ui` copies `InterVariable.woff2` (Inter
  4.1, about 350 KB) and its licence to `priv/static/fonts`, and `theme.css`
  declares it with `font-display: swap`. Before, the font was named but never
  loaded, so every screen used the system font.

- **Phone tables and menus.** Row actions in the roles, domains, custom domains
  and token tables, and the members row menu, open as a bottom sheet on a phone
  (a popover, so a table's scroll box can no longer clip it). The roles table
  moves the type under the name on a phone. The Google and Microsoft sign-in
  buttons carry their marks, and on sign-up they sit above the form. In the
  collapsed sidebar, Escape hides a flyout or tooltip that hover or focus
  opened.

- **A common UI, without daisyUI.** The generated screens now use plain Tailwind
  v4 and shared components: a sidebar layout that collapses to an icon rail
  (remembered in the browser), a split-hero sign-in and sign-up page, stat cards
  on the dashboard, and a members list with a filter drawer, removable filter
  chips, a searchable combobox, and pagination. Colours, radii, shadows and the
  font are tokens in `assets/css/theme.css`. `mix dwarpal.gen.ui` also copies
  `core_components.ex` now.
  The audit log, invitations, and the admin users and workspaces lists share
  the members pattern: a filter drawer, removable filter chips, search and
  pagination, with the filters kept in the address. Invitations are sent from
  a drawer. A small `ListParams` module (copied by `mix dwarpal.gen.ui`) holds
  the paging and address helpers.
  Roles, domains, custom domains, apps, API tokens, sessions and passkeys are
  tables now too, with the same search, filter drawer, chips and pagination.
  Short forms open in a drawer (claim a domain or host, set a domain's joining
  rules, create a token, add a passkey); a role has its own pages,
  `/w/:slug/roles/new` and `/w/:slug/roles/:id/edit`. An expired password-reset
  link now lands on the forgot-password page, and closed invitations link back
  to sign-in. Re-run `mix dwarpal.gen.ui` to pick up the new role page and
  route.

### Added

- **Paging in the database for the audit log and the platform lists.**
  `Audit.list/2` and `Audit.list_platform/2` take `:offset`, with
  `Audit.count/2` and `Audit.count_platform/2` for the total. `Admin.search_users/3`
  and `Admin.search_workspaces/3` take `:offset` and a `:status` list
  (`"suspended"`, `"locked"` for users; `"suspended"`, `"deleted"` for
  workspaces), with `Admin.count_users/3` and `Admin.count_workspaces/3`. The
  generated lists no longer stop at 500 rows.

- **Sign-up with just an email.** `Dwarpal.Accounts.sign_up_passwordless/3`
  registers a person without a password and emails a sign-in link; following it
  verifies the address and signs them in. The generated sign-up screen offers
  it as **Email me a link instead** when `tenancy: :none`. Re-run
  `mix dwarpal.gen.ui` to pick it up.

- **Enterprise SSO per workspace (ID-14).** A workspace can sign its people in
  through its own OIDC identity provider (Okta, Microsoft Entra ID, Google
  Workspace, Auth0, …), building on verified domains (IN-04). A new `Dwarpal.Sso`
  context stores each workspace's connection (`Dwarpal.Workspaces.SsoConnection`,
  the `dwarpal_workspace_sso` table) with the client secret encrypted
  (`Dwarpal.Crypto`), and drives the OIDC flow through `Assent.Strategy.OIDC`.
  When a connection is **enabled**, anyone at the workspace's verified domains
  gets a single-sign-on option on the sign-in page; when **enforced**, password,
  magic-link and social sign-in are refused for those domains. The provider's
  email is trusted only for the workspace's own verified domains. Generated
  screens: a workspace **SSO** admin screen and the sign-in entry (`mix
  dwarpal.gen.ui`). Off until you set `sso.enabled` with an `encryption_key`.

- **Dedicated-instance mode (WS-15).** The same code runs as shared,
  many-workspace SaaS or as a one-tenant deployment — config alone decides.
  `workspace: [dedicated: "acme"]` makes every request resolve to that workspace
  via a new built-in `Dwarpal.Workspaces.Resolver.Dedicated` (selected
  automatically by `Resolver.current`, regardless of URL slug or host), and
  `Dwarpal.Workspaces.dedicated?/0` / `dedicated/0` let the UI hide the workspace
  switcher and creation (the generated workspace-list and new-workspace screens
  redirect into the one workspace). Links keep the usual `/w/:slug` paths, so the
  router is unchanged. Membership is still enforced when the scope loads. No
  migration.

- **Resolve a workspace from a subdomain (WS-05).** A built-in
  `Dwarpal.Workspaces.Resolver.Subdomain` that reads the workspace from the
  leftmost label of the request host — under a base domain of `app.com`,
  `acme.app.com` is the `acme` workspace. Turn it on with
  `workspace: [resolver: Dwarpal.Workspaces.Resolver.Subdomain, subdomain: [base:
  "app.com", reserved: ["www"]]]` and mount the workspace screens at the root of
  the subdomain (the resolution plug already reads the host). Strict: the base
  domain itself, a reserved subdomain, an unrelated host and a deeper
  multi-label host all resolve to no workspace. Membership is still checked when
  the scope loads. No migration.

- **Workspace audit viewer (AU-02).** A per-workspace screen at `/w/:slug/audit`
  (guarded by `audit:read`) that lists security events and filters them by
  action, actor and a date range, with a CSV export of the filtered log via
  `GET /w/:slug/audit/export.csv`. Extends `Dwarpal.Audit.list/2` with `:actor`,
  `:since` and `:until` options and makes it preload each event's actor, and
  adds `Dwarpal.Audit.export_csv/2` (RFC 4180, columns time/action/actor/IP/
  metadata). Adds a generated `WorkspaceLive.Audit` screen, an `AuditController`
  for the download, and an **Audit log** link on the workspace dashboard. No
  migration.

- **Platform admin console (AD-02).** A console for the people who run the
  product, separate from any workspace, at `/admin`. Operators can search users
  by email or name, suspend an account or lift the suspension, and reset a
  user's sign-in; and search workspaces and suspend or lift them (WS-10). Adds
  the `Dwarpal.Admin` context (`search_users/3`, `search_workspaces/3`,
  `get_user/2`, `suspend_user/2`, `unsuspend_user/2`, `reset_sign_in/2`).
  Suspending a user is a new account state: it blocks password sign-in, magic
  links and any live session until it is lifted, backed by a new `suspended_at`
  column (`Dwarpal.Accounts.suspended?/1`) and a `users_suspension` migration.
  Resetting a sign-in ends all of the user's sessions and clears any
  failed-attempt lockout. Viewing needs `platform_users:read` /
  `platform_workspaces:read` (the `support` role has these); acting on a user
  needs the new `platform_users:manage`, and on a workspace the existing
  `platform_workspaces:suspend` (only `platform_admin`). Actions are audited
  (`user.suspended`, `user.unsuspended`, `user.sign_in_reset`). Adds generated
  `AdminLive.Users` and `AdminLive.Workspaces` screens and an **Admin** link in
  the sample layout for operators.

- **Passkeys (ID-13).** Passwordless sign-in with WebAuthn / FIDO2: a user
  registers passkeys from account settings and signs in with one (device,
  fingerprint or security key) instead of a password. The private key never
  leaves the authenticator; only the public key and a signature counter are
  stored (`Dwarpal.Accounts.Passkey`), and sign-in is a phishing-resistant
  challenge–response. Adds the `Dwarpal.Passkeys` context (`registration_options/2`,
  `register/4`, `authentication_options/1`, `authenticate/3`, `list/1`,
  `delete/2`), built on the [Wax](https://hex.pm/packages/wax_) library (new
  dependency). Off until the new `passkeys.enabled` setting is on and `rp_id` and
  `origin` are configured. Adds a generated **Passkeys** settings screen, a
  "Sign in with a passkey" option on the sign-in page (email-first), a
  `POST /users/passkey` finalize route, and a `dwarpal_user_passkeys` migration.
  The browser ceremonies run in colocated LiveView JavaScript hooks.

- **Impersonation for support (AD-03).** A platform operator can view the app as
  another user. The operator stays signed in as themselves; the impersonation is
  an overlay on their session, so leaving it restores them at once and there is
  no server-side state to keep in step across nodes. While it is active
  `current_scope.user` is the person being viewed and `current_scope.impersonator`
  is the operator (`Dwarpal.Scope.impersonating?/1`), so every permission check
  runs as that person. Off until the new `impersonation.enabled` setting (config
  or `Dwarpal.Settings`); starting one needs the new platform permission
  `platform_users:impersonate`, which `platform_admin` holds and the default
  `support` role is also given. An operator cannot impersonate themselves or
  another platform operator. Each one is time-limited
  (`impersonation.ttl_seconds`, 30 minutes by default). Both starting and leaving
  are audited (`user.impersonation_started`, `user.impersonation_stopped`). Adds
  the `Dwarpal.Impersonation` context, the `Dwarpal.Auth.impersonate/2` and
  `stop_impersonating/1` plug helpers, a generated `ImpersonationController` with
  `POST /impersonate/:user_id` and `DELETE /impersonation`, and a
  `Dwarpal.Components.impersonation_banner/1` shown on every page. No migration.

- **Custom domains per workspace (WS-06).** A workspace can serve on its own
  hostname (e.g. `app.acme.com`) instead of `/w/:slug`. A member with
  `members:manage` claims the host through the new `Dwarpal.Workspaces.CustomDomains`
  context (`claim/2`, `verify/2`, `remove/2`, `list/1`), proves control with a
  DNS TXT record (`dwarpal-verify=<token>`), and from then on requests on that
  host resolve to the workspace via the new `Dwarpal.Workspaces.Resolver.CustomDomain`
  (chain it ahead of the slug resolver). A host routes nothing until verified,
  and a verified host belongs to exactly one workspace. Resolution still runs the
  membership check, so a custom host never grants access on its own. The feature
  is off until `custom_domains.enabled` (config or `Dwarpal.Settings`); turning it
  off stops routing. Adds a generated **Custom domains** screen and a
  `dwarpal_custom_domains` migration. Distinct from IN-04 join-by-domain, which
  matches *email* domains. TLS is left to your proxy/CDN.

- **Workspace data export (WS-16).** An owner can download a JSON file of a
  workspace's data — its profile, members, custom roles, setting overrides,
  domains, enabled apps, pending invitations and plan — through the new
  `Dwarpal.Workspaces.export_workspace/1`, which returns `{:ok, map}`,
  `{:error, :forbidden}` (not the owner) or `{:error, :disabled}` (the feature is
  off). Add your own data under the `"app"` key with the new
  `c:Dwarpal.Callbacks.export_workspace_data/1` callback. Gated by the new
  `workspace.export_enabled` setting (off by default; set in config or flip it at
  runtime with `Dwarpal.Settings`). The generated workspace **Settings** screen
  shows a **Download workspace data** button under those conditions. The audit
  log is not included. No migration.

- **Custom roles per workspace (RP-08).** With `config :dwarpal, custom_roles:
  [enabled: true]`, a workspace can define its own roles in the database, on top
  of the global config `:roles`, through the new `Dwarpal.Roles` context
  (`create/2`, `update/3`, `delete/2`, `list/1`, `grantable_permissions/1`).
  Managing them needs the new `roles:manage` permission (the default `admin` role
  has it). Custom roles are **additive and safe**: a custom name may not reuse a
  config role name, a role may grant only permissions its author already holds
  and never `:all`, and deleting a role in use strips it from the members who
  hold it (they keep their other roles). Custom roles are assigned to members and
  invitations exactly like config roles. Changing one publishes a `roles_changed`
  event so open pages re-resolve. The generated **Roles** screen gains create /
  edit / delete when the feature is on. Off by default, so nothing changes until
  you opt in. Adds a `dwarpal_workspace_roles` migration.

- **JWT access tokens (TK-03).** API access tokens can now be issued as standard
  **RS256 JWTs** instead of Dwarpal's internal token, so any client, API gateway
  or sidecar can verify them with an off-the-shelf JWT library and the public
  key. Set `tokens.access_format: :jwt` and give `tokens.jwt.signing_key` (an RSA
  private key PEM); the public half is published at `GET /api/jwks` under its
  RFC-7638 thumbprint `kid`. Tokens carry `iss`, `aud`, `sub`, `iat`, `nbf`,
  `exp`, `jti` and a `scope` claim. The format is chosen in config (the keys live
  there); `:jwt` without a signing key refuses to boot. `Dwarpal.ApiTokens.verify_access/1`
  accepts **both** formats, so switching never rejects a token minted moments
  before, and `extra_public_keys` keeps old keys valid across a rotation. The
  default stays `:internal`, so nothing changes until you opt in. Refresh and
  personal tokens are unaffected. Adds a `jose` dependency.

### Upgrade notes

- **New UI (no daisyUI).** Re-run `mix dwarpal.gen.ui` (it shows a diff before
  overwriting a file you changed). Then, in `assets/css/app.css`, remove the
  daisyUI `@plugin` lines and add `@import "./theme.css";` after Tailwind; drop
  `:daisyui` from `mix.exs`. Copy the sidebar script from
  `root.html.heex` and use the new `Layouts.app` if you want the sidebar. Inter
  is bundled: `mix dwarpal.gen.ui` copies it to `priv/static/fonts`, and
  `"fonts"` must be in your `static_paths`.

- Run `mix dwarpal.gen.migrations` and then `mix ecto.migrate` to add the
  `workspace_roles` table (RP-08), the `workspace_custom_domains` table
  (WS-06, the `dwarpal_custom_domains` table), the `users_passkeys` table
  (ID-13, the `dwarpal_user_passkeys` table) and the `users_suspension`
  migration (AD-02, a `suspended_at` column on `dwarpal_users`). The passkeys
  and suspension changes are identity ones, so every app gets them, workspaces
  or not; the two workspace tables are skipped by an app without workspaces
  (`tenancy: :none`).
- The platform admin console (AD-02) has screens: re-run `mix dwarpal.gen.ui` to
  pick up `AdminLive.Users` and `AdminLive.Workspaces` under `/admin`. Acting on
  a user needs the new `platform_users:manage` permission, which `platform_admin`
  holds; no change is needed for existing roles.
- The workspace audit viewer (AU-02) has a screen too: the same
  `mix dwarpal.gen.ui` picks up `WorkspaceLive.Audit` and the `AuditController`
  under `/w/:slug/audit`. No migration; it reads the existing audit log.
- Enterprise SSO (ID-14) adds the `workspace_sso` table (the
  `dwarpal_workspace_sso` table): run `mix dwarpal.gen.migrations` and
  `mix ecto.migrate`. It is a workspace table, skipped by an app without
  workspaces (`tenancy: :none`). SSO is off until you set `sso.enabled` with an
  `encryption_key`. Re-run `mix dwarpal.gen.ui` to pick up the workspace **SSO**
  screen and the sign-in option. It reuses the existing `assent` dependency (the
  one behind social sign-in), so there is no new dependency.
- Passkeys (ID-13) are off until you set `passkeys.enabled`, with `rp_id` and
  `origin` configured. To offer them, re-run `mix dwarpal.gen.ui` to pick up the
  new **Passkeys** settings screen and the sign-in option. This release adds the
  `wax_` dependency.
- Impersonation (AD-03) needs no migration and is off until you set
  `impersonation.enabled`. To offer it, re-run `mix dwarpal.gen.ui` to pick up the
  new `ImpersonationController` and routes, and add the banner to your app layout:
  `<Dwarpal.Components.impersonation_banner current_scope={@current_scope} />`
  (`mix dwarpal.install` does both). The default `support` platform role now also
  holds `platform_users:impersonate`; override `config :dwarpal, platform_roles:`
  if you do not want that.

## 0.5.0 (2026-12-13)

The workspace-lifecycle release: transfer ownership, the suspend/soft-delete/
restore/purge lifecycle, bulk invite from CSV, plan limits, join by verified
email domain, and per-workspace settings.

### Added

- **Per-workspace settings (CF-10).** A runtime setting marked
  `workspace?: true` can now be overridden for a single workspace.
  `Dwarpal.Settings.get/2` resolves **workspace override → global override →
  config default**, so a workspace keeps the global value until it sets its own
  and reverts when it is cleared. `Dwarpal.Settings.put/3` and `delete/2` are
  permission-gated (`settings:edit`) workspace actions; `describe/1` lists each
  overridable key with its effective value, inherited default and whether it is
  overridden. Overrides live in a separate, RLS-protected
  `dwarpal_workspace_settings` table that never exists in an identity-only
  (`:none`) app. In this first cut only `invitations.max_bulk_rows` is
  workspace-overridable (`workspace_keys/0`), and the generated workspace
  settings screen surfaces it. A new migration, `workspace_settings`, adds the
  table.
- **Join by email domain (IN-04).** A workspace can admit people by their email
  domain instead of inviting each one. With `Dwarpal.Workspaces.Domains` it
  claims a domain, verifies control with a DNS TXT record
  (`dwarpal-verify=<token>`), and sets a policy (`auto_join`, `join_role` —
  never `owner` — and `include_subdomains`). On every sign-in,
  `join_by_domain/1` (called from `Dwarpal.Auth.create_session/3`, wrapped so it
  can never block a login) adds an account whose confirmed email matches a
  verified, auto-join domain. A pending invitation wins over auto-join; a
  suspended, soft-deleted or seat-capped workspace admits no one; and someone
  already a member keeps their role. Public email providers cannot be claimed
  (`domains.blocklist`), and a verified domain belongs to one workspace only.
  The whole feature is off until `domains.enabled` (config and a runtime
  setting). DNS lookups are injectable for tests
  (`config :dwarpal, domains: [dns: ...]`). The generated UI adds a **Domains**
  screen. A new migration, `workspace_domains`, adds the
  `dwarpal_workspace_domains` table. New guide: **Join by email domain**.
- **Plan limits (AP-03).** `Dwarpal.Plans` stores a workspace's plan — `name`,
  `seats`, `apps` (an allowlist of app ids) and host-defined `quotas` — and
  enforces the two Dwarpal owns. **Dwarpal does not bill:** the host's billing
  calls `Dwarpal.Plans.put/2` (a system write) and Dwarpal reads it.
  `Dwarpal.Invitations` refuses an invite past the seat cap with
  `{:error, :seat_limit}`, counting members plus open invitations so a burst of
  invites cannot overshoot; re-invites reuse a seat and revoked/expired invites
  free one, and accepting a reserved invitation never fails on seats.
  `Dwarpal.Apps.enable/2` refuses an app outside the plan with
  `{:error, :app_not_in_plan}`. Usage quotas are stored and read
  (`Dwarpal.Plans.quota/2`) but enforced by the host. Downgrades are soft:
  nothing already there is removed; only new adds are refused. A workspace with
  no plan row uses a configured default (`config :dwarpal, plans: [...]`),
  unlimited unless set. The generated UI shows seat usage on the invitations
  screen and surfaces both errors. A new migration, `workspace_plans`, adds the
  `dwarpal_workspace_plans` table. New guide: **Plan limits**.
- **Workspace lifecycle: suspend, delete, restore, purge (WS-10).** A workspace
  now has a `status` and a soft-delete timestamp. The owner (the new
  `workspace:delete` permission, held by the `owner` role) soft-deletes their
  workspace with `Dwarpal.Workspaces.soft_delete_workspace/1`: it is hidden at
  once (it stops resolving and leaves `list_workspaces/1`) and can be listed and
  restored — `list_deleted_workspaces/1`, `restore_workspace/2` — until
  `workspace.deleted_retention_days` (a runtime setting, 30 by default) have
  passed. `suspend_workspace/2` and `unsuspend_workspace/2` are platform
  operations (the `platform_workspaces:suspend` platform permission); a
  suspended workspace is refused with `Dwarpal.Workspaces.SuspendedError` (403).
  `purge_due_workspaces/0` hard-deletes expired soft-deletes, running the new
  `c:Dwarpal.Callbacks.delete_workspace_data/1` callback first so the host can
  remove its own rows. The generated UI adds a "Delete workspace" action to
  workspace settings and a "Recently deleted" area with restore to the picker. A
  new migration, `workspace_lifecycle`, adds the `status` and `deleted_at`
  columns.
- **Bulk invite from CSV (IN-03).** `Dwarpal.Invitations.bulk_invite/3` invites
  many people from a CSV (one per line, email then roles), skipping a header and
  blank lines. It returns a per-row report in file order — `{:ok, invitation}`
  or `{:error, reason}` per line, including `:duplicate` for an address repeated
  in the file — so a bad row never stops the others. The row count is capped by
  the new `invitations.max_bulk_rows` setting (100 by default). The generated
  invitations screen gains a "Invite many from CSV" form with a per-row result.
  No migration.
- **Transfer workspace ownership (WS-09).** `Dwarpal.Members.transfer_ownership/3`
  hands ownership to another member: the target gains the `owner` role and the
  acting owner steps down, keeping their other roles (or an explicit
  `outgoing_roles:` when `owner` was their only role). Only an owner may do it,
  and because the target is promoted in the same locked step there is always an
  owner left, so the last-owner rule (RP-07) is never tripped. The generated
  members screen gains a "Make owner" action, shown to owners on other members.
  No migration.

### Upgrade notes

- Run `mix dwarpal.gen.migrations` to copy the new `workspace_lifecycle`,
  `workspace_plans`, `workspace_domains` and `workspace_settings` migrations,
  then `mix ecto.migrate`.
  `workspace_lifecycle`
  adds a `status` column (default `"active"`) and a nullable `deleted_at` to
  `dwarpal_workspaces`; existing rows become active workspaces. `workspace_plans`
  adds the `dwarpal_workspace_plans` table; workspaces with no row are unlimited
  (or the `config :dwarpal, plans:` default). `workspace_domains` adds the
  `dwarpal_workspace_domains` table for join-by-domain, which stays off until you
  set `domains.enabled`. `workspace_settings` adds the
  `dwarpal_workspace_settings` table for per-workspace setting overrides. All
  four are tenancy migrations, so an identity-only (`:none`) app is unaffected.
  Schedule
  `Dwarpal.Workspaces.purge_due_workspaces/0` (e.g. a daily job) to remove
  soft-deleted workspaces after their retention period — nothing runs it
  automatically.

## 0.4.0 (2026-12-13)

### Added

- **API tokens for non-browser clients (AT-02, AT-03, TK-01).** `Dwarpal.ApiTokens`
  issues a signed, short-lived access token (`tokens.access_ttl_minutes`,
  verified with no database hit) and an opaque, hashed refresh token
  (`tokens.refresh_ttl_days`) that rotates on use, plus user-created **personal
  access tokens** — named, scoped, expiring, revocable, stored hashed. New
  `Dwarpal.Auth` plugs let each router pipeline choose its credentials (AT-03):
  `fetch_api_token` reads an `Authorization: Bearer` token, `require_authenticated_api`
  answers `401` as JSON instead of redirecting, and `require_scope/2` gates a
  route on a token scope. The feature stays off until `token_signing_secret` is
  set and `api_tokens.enabled` is on. The generated UI adds a token controller
  (`POST /api/tokens`, `/api/tokens/refresh`, `GET /api/me`) and a personal-token
  management screen. A new core migration, `users_api_tokens`, adds the
  `dwarpal_api_tokens` table. New guide: **API access and tokens**.
- **Service tokens for server-to-server calls (TK-02).** `Dwarpal.ServiceTokens`
  issues opaque, hashed tokens (prefix `dws_`) that authenticate a *service*
  rather than a user — the Python/FastAPI worker case. Each has a service name
  and its own scopes and may be non-expiring. `fetch_api_token` now accepts a
  user token or a service token, carrying the service on `Dwarpal.Scope.service`
  (new `Scope.authenticated?/1` is true for either principal). Provision them
  with the new `mix dwarpal.service_token` task (create/list/revoke). The feature
  has its own flag, `service_tokens.enabled`, off until `token_signing_secret` is
  set. A new core migration, `service_tokens`, adds the `dwarpal_service_tokens`
  table.

### Upgrade notes

- Run `mix dwarpal.gen.migrations` and then `mix ecto.migrate` to add the
  `dwarpal_api_tokens` and `dwarpal_service_tokens` tables.
- API tokens are off and need no action. To offer them, set
  `token_signing_secret` (base64 of 32 random bytes), turn on
  `api_tokens.enabled`, re-run `mix dwarpal.gen.ui` to pick up the token screen
  and controller, and add the `:api` and `:api_authenticated` pipelines to your
  router (`mix dwarpal.install` does this).
- Service tokens are off and need no action. To offer them, set
  `token_signing_secret`, turn on `service_tokens.enabled`, and provision tokens
  with `mix dwarpal.service_token create <name>`.

## 0.3.0 (2026-12-12)

### Added

- **Runtime settings (`Dwarpal.Settings`).** A database-backed store that
  overrides chosen config values at runtime, so a feature can be switched on or
  off, or a tunable changed, without a deploy. Config holds the defaults; a row
  in `dwarpal_settings` overrides one, and a key with no row reads exactly as
  config says. `Dwarpal.Settings.get/1`, `enabled?/1`, `put/2`, `delete/1` and
  `describe/0`. No secret is ever stored in the table. Reads are cached, and a
  change is broadcast over `pubsub` so every node picks it up without a deploy.
  The pattern: secrets and setup config stay in config, the on/off flag lives in
  the store, and a feature stays off while the config it needs is missing.
- The audit log (`audit.enabled`, `audit.store_ip`), the OAuth providers
  (`sign_in.google`, `sign_in.microsoft`) and the failed-sign-in lockout
  (`lockout.max_attempts`, `lockout.duration_minutes`) now read these settings
  through `Dwarpal.Settings`. With no override set, behaviour is unchanged.
- `mix dwarpal.config.check` prints the effective `config :dwarpal` with secret
  values masked, and every runtime setting with its value and whether it is a
  database override or the config default.
- `mix dwarpal.settings` lists, sets and unsets runtime settings from the
  command line.
- A new core migration, `create_settings`, adds the `dwarpal_settings` table. It
  is part of every tenancy mode, `:none` included.
- **Security emails (SE-04).** Two opt-in notices, both off by default and
  runtime-toggled: a new-device sign-in notice
  (`email.security_notices.new_device`) sent when a user signs in from a browser
  user agent not seen on their sessions before, and a password-changed notice
  (`email.security_notices.password_change`) sent on a password change or reset.
  New email templates `:new_device` and `:password_changed` (English and Hindi).
- **Sessions: "sign out all other devices" and last-seen (ID-10).**
  `Dwarpal.Accounts.revoke_other_user_sessions/2` ends every session but the
  current one, and the generated "your devices" screen gains a button for it.
  `list_user_sessions/2` now also returns `:last_used_at` for each session,
  refreshed as the session is used (at most once every few minutes, so a read
  does not write on every request); the screen shows it as "Last active".
- A new core migration, `users_session_last_used`, adds the `last_used_at`
  column to `dwarpal_user_tokens`.
- **Two-factor sign-in (TOTP) with recovery codes (ID-12).** `Dwarpal.TwoFactor`
  enrolls, confirms, verifies and disables an authenticator-app second factor,
  plus one-time recovery codes (stored as Argon2 hashes). The TOTP secret is
  encrypted at rest with `Dwarpal.Crypto` (AES-256-GCM) using a new
  `encryption_key` config value, so two-factor stays off until the key is set;
  `two_factor.enabled` is also a runtime setting. `Dwarpal.Auth` gains
  `two_factor_required?/1`, `start_two_factor/3`, `pending_two_factor_user/1` and
  `complete_two_factor/1` to hold a sign-in for the second factor, and the
  generated screens add a management page and a sign-in challenge. All three
  sign-in methods are gated: password, magic link and OAuth, with a "remember
  this device" choice (a signed cookie that skips the code on that browser for
  `two_factor.remember_device_days`, default 30). A new core migration,
  `users_two_factor`, adds the `dwarpal_user_totps` table. Needs the new
  `{:nimble_totp, "~> 1.0"}` dependency.
- **Account data export and deletion (ID-16).** `Dwarpal.Accounts.export_user_data/1`
  returns a JSON-encodable map of the user's account, sign-in providers and
  sessions; `request_account_deletion/1` schedules the account for deletion
  after a grace window (`account.deletion_grace_days`, default 30) and signs the
  user out, `cancel_account_deletion/1` undoes it, and `purge_due_account_deletions/0`
  (which the host schedules) runs the host's delete hook and removes the account.
  Two return-aware `Dwarpal.Callbacks` let the host join in: `export_user_data/1`
  adds its own data to the export under `"app"`, and `delete_user_data/1` deletes
  its own rows inside the purge transaction (returning `{:error, _}` aborts it).
  Runtime settings `account.export_enabled`, `account.deletion_enabled` and
  `account.deletion_grace_days`. The generated settings screen gains a data
  download and a delete/cancel control. A new core migration,
  `users_deletion_schedule`, adds the `deletion_scheduled_at` column to
  `dwarpal_users`.
- **`mix dwarpal.gen.ui` shows a diff on re-run (UI-07).** A file you have not
  touched is reported as unchanged; one that now differs from the template
  (your edits, or a template an upgrade changed) is shown as a diff and you are
  asked, per file, whether to overwrite it. `--force` still overwrites every
  changed file without asking, and a prompt with no terminal to answer at keeps
  your file. The diff is dependency-free.

- Run `mix dwarpal.gen.migrations` and then `mix ecto.migrate` to add the
  `dwarpal_settings` and `dwarpal_user_totps` tables, the `last_used_at` and
  `deletion_scheduled_at` columns. Until you set an override, every setting
  keeps its current config value, so nothing else changes.
- Scheduled accounts are only purged when you call
  `Dwarpal.Accounts.purge_due_account_deletions/0` (there is no built-in
  scheduler); run it from a periodic job.
- Two-factor sign-in is off and needs no action. To offer it, add
  `{:nimble_totp, "~> 1.0"}`, set `encryption_key` (base64 of 32 random bytes)
  and turn on `two_factor.enabled`, then re-run `mix dwarpal.gen.ui` to pick up
  the enrollment and challenge screens.

## 0.2.1 (2026-12-11)
Fixes and small additions found while moving a real app onto `tenancy: :none`.

### Added

- `email: [async: true]`, or `async: true` on one call, for
  `request_login_link/3`, `request_password_reset/3` and `sign_up/3`: the token
  and email are made in a background task, so the answer does not wait for the
  mail server and does not show which addresses have accounts. A failed send is
  logged. `Dwarpal.Accounts.await_deliveries/1` waits for them in tests.
- Every email's assigns hold `:email`, the address it is sent to (for
  `:change_email_instructions`, the new address). The invitation already had it.
- `mix dwarpal.install --no-locale-plug` leaves out `plug Dwarpal.Locale`, for an
  app with its own locale plug (both assign `:locale`).

### Fixed

- `Dwarpal.Captcha`: a module's `required?/1` was ignored on the first call in a
  VM where the module was not loaded yet (dev, tests), so the check was asked
  for when it should not have been. The module is now loaded first. The
  documentation example no longer decides from whether the account exists.
- With `tenancy: :none`, `dwarpal_audit_events` no longer gets row-level
  security. Nothing sets the workspace in that mode, so a database role that
  does not own the table could not write audit events and a failed sign-in
  raised. The policy moved to a new migration, `v1_workspace_audit_rls`, that
  only workspace apps get.
- `mix dwarpal.install --no-ui` no longer adds `import MyAppWeb.DwarpalRouter`
  and `dwarpal_routes`, which stopped the router compiling because the module
  comes with the screens. It says to run `mix dwarpal.gen.ui` and then the
  installer again. The closing notice asks for a row-level-security database
  role only when the app has workspaces.

### Upgrade notes

- **Apps with workspaces** (`:personal` or `:workspaces`): the installer or
  `mix dwarpal.gen.migrations` copies one new migration,
  `v1_workspace_audit_rls`. It re-creates the policy you already have, so it
  changes nothing.
- **Apps with `tenancy: :none` that ran 0.2.0's migrations** still have the
  policy on `dwarpal_audit_events`. It does no harm while the app connects as
  the table's owner. To remove it, in a migration of your own:
  `DROP POLICY IF EXISTS dwarpal_tenant_isolation ON dwarpal_audit_events` and
  `ALTER TABLE dwarpal_audit_events DISABLE ROW LEVEL SECURITY`.

## 0.2.0 (2026-12-11)

Highlights: workspaces are now optional. Choose `tenancy: :none` (accounts and
sign-in only), `:personal` (a workspace per user) or `:workspaces` (the default,
and what 0.1.0 does), and add workspaces later with the installer without
losing data. Read [Choosing how your app uses workspaces](guides/tenancy.md).
An app that already runs 0.1.0 keeps working: it needs one new migration (see
**Upgrade notes**) and gets the fixes listed under the fifth part.

### Tenancy modes (first part)

- `Dwarpal.Tenancy` names three modes: `:none` (identity only), `:personal`
  and `:workspaces` (the default, and what 0.1.0 does).
- `mix dwarpal.gen.migrations`, `mix dwarpal.gen.ui` and `mix dwarpal.install`
  take `--tenancy`. With `none` they copy only the identity migrations and
  screens, and the router macro is called as `dwarpal_routes(:none)`. Running
  them again with `workspaces` adds the rest.
- New migration `v1_workspace_foreign_keys`. `dwarpal_audit_events.workspace_id`
  and `dwarpal_users.last_workspace_id` are now plain columns in the identity
  migrations, and this migration adds their foreign keys when workspaces are
  installed.

### Apps without workspaces (second part)

- A scope with a user and no workspace is a supported case. Its workspace
  permission checks are `false`; platform roles work.
- `Dwarpal.Query.owned/3`, `put_owner/3` and `user_id!/1` filter and set data
  by `user_id` (or another column) the way `scoped/2` does for workspaces.
- `Dwarpal.Audit.list_platform/2` reads the whole audit log, including events
  with no workspace. It needs the platform permission `platform_audit:read`,
  which `platform_admin` holds.
- A test runs the sign-up, sign-in, magic link, reset, provider sign-in,
  lockout and audit flows against a database that has only the identity
  tables.

### The `tenancy` option (third part)

- `config :dwarpal, tenancy: :none | :personal | :workspaces` (default
  `:workspaces`). The generators and the installer use it when `--tenancy` is
  not given, and the installer writes it.
- With `:none`, row-level security is off, `Dwarpal.Workspaces` raises
  `Dwarpal.TenancyError` with a message that says what to do, and a config that
  needs workspaces is refused at boot: `workspace.personal_workspace: true`,
  `apps`, or an `rls: [enabled: true]` that was written down.
- With `:personal`, every user gets a personal workspace when their email is
  verified, and turning `workspace.personal_workspace` off is refused.

### Workspace resolvers (fourth part)

- `Dwarpal.Workspaces.Resolver` is a behaviour that finds a request's
  workspace. `Resolver.Slug` (the default, `/w/:slug`) and `Resolver.Personal`
  (each user's own workspace, nothing in the URL, the default with
  `tenancy: :personal`) are built in. Set one with `workspace: [resolver: Mod]`
  or per pipeline: `plug :fetch_current_workspace, resolver: Mod`, and per
  LiveView session: `{Dwarpal.Auth.LiveHooks, {:require_workspace, resolver: Mod}}`.
- A resolver only names a slug. The membership check still decides access.
- `Dwarpal.Workspaces.path/2` follows the resolver.
- `tenancy: :personal` no longer copies the workspace, member and invitation
  screens, and `dwarpal_routes(:personal)` has no workspace routes: a personal
  workspace has no members to manage. Your own pages use `fetch_current_workspace`.

### For apps that bring users from elsewhere (sixth part)

- `Dwarpal.LegacyHasher` is a behaviour for password hashes made by another
  system; `Dwarpal.LegacyHasher.Bcrypt` handles bcrypt (it needs
  `bcrypt_elixir`, an optional dependency). Set it with
  `sign_in: [password: [legacy_hasher: Mod]]`. A right password signs in and the
  hash is replaced by an Argon2 one (audit event `user.password_rehashed`).
  New and changed passwords are always Argon2.
- `Dwarpal.Import.users/2` creates users from rows with their hashes,
  provider sign-ins, platform roles and creation dates, gives verified people a
  personal workspace where the app uses them, skips accounts that exist, can
  be run again, has a `dry_run`, and returns a map of old ids to new ones.
- `sign_in: [microsoft: [trusted_tenants: [...], email_claim: ...]]` treats a
  Microsoft address as verified for the listed tenants (`:personal` for personal
  accounts). Off by default.
- `Dwarpal.Accounts.sign_up/3` is the sign-up step in one call (rate limit,
  captcha, register, email), and `sign_in: [registration: [quiet: true]]` makes
  it answer the same for an address that already has an account, which then
  gets a sign-in link. The generated registration screen uses it.
- `Dwarpal.Captcha` is a behaviour for a Turnstile-style check, with
  `captcha: [module:, param:, actions:]`. `authenticate/3`,
  `request_login_link/3`, `request_password_reset/3` and `sign_up/3` take
  `captcha:` and can return `{:error, :captcha}`. The generated screens read
  the answer from the request and pass it on; the widget is yours to add.
- `email: [hook: Mod]` (`Dwarpal.Email.Hook`) changes every email before it is
  delivered, to add headers.
- The generated screens have a new text, "Please complete the check and try
  again." (the Hindi is a first draft). Run `mix dwarpal.gen.ui --only
  screens,gettext --force` into a clean branch to compare.

### Adding workspaces later (fifth part)

- `mix dwarpal.install --tenancy workspaces` (or `personal`) on an app that was
  installed with `none` copies the missing migrations after the existing ones,
  changes the `dwarpal_routes(...)` call, adds the screens and updates the
  config. Going back to `none` is refused: it is done by hand.
- `mix dwarpal.tenancy.backfill [--dry-run]` and
  `Dwarpal.Workspaces.backfill_personal_workspaces/1` give every existing user
  with a verified email a personal workspace. Safe to run again.
- `Dwarpal.Migration.adopt_table/2` and `unadopt_table/2` move a table of the
  app's own from `user_id` to `workspace_id` with row-level security.
- The installer now imports `MyAppWeb.UIComponents` and `Dwarpal.Components` in
  the web module's `html_helpers`; without it the generated screens did not
  compile in an app made from scratch. Apps that already have the imports are
  left as they are.
- The generated screens no longer pass `class` to `<.header>`, which Phoenix's
  own `CoreComponents` does not accept; they wrap it in a `<div>` instead.
- Fixed: creating or renaming a workspace failed with "transaction is not
  started" when row-level security was off and nothing else had opened a
  transaction (it only showed outside tests).
- CI installs Dwarpal into a new Phoenix app with `none`, upgrades it to
  `workspaces`, and tests both, on the same database.

**Upgrade notes**

- Run `mix dwarpal.gen.migrations` and `mix ecto.migrate`. If you copied the
  0.1.0 migrations the new one changes nothing: it adds a key only when it is
  missing, and those two keys already exist.
- Copy the updated router macro with `mix dwarpal.gen.ui --only screens --force`
  into a clean branch if you want `dwarpal_routes(:none)`; `dwarpal_routes()`
  is unchanged.
- `mix dwarpal.gen.migrations` now numbers new files after the newest
  migration already in the folder, so a later run always sorts after an
  earlier one.

## 0.1.0 (2026-12-11)

First version, built in phases.

### Identity

- Accounts with email and password (Argon2), email links, and Google and
  Microsoft sign-in; email verification, password reset, email change.
- Server-side sessions with "remember me", a list of signed-in devices and
  sign-out per device.
- Profile: name, avatar, language, time zone.

### Workspaces, roles and apps

- Workspaces (tenants) with slugs, slug redirects, a last-used workspace and an
  optional personal workspace.
- Roles and permissions from config, platform roles, last-owner protection and
  "nobody grants beyond their own permissions".
- Members and invitations (single-use, hashed links bound to a verified email).
- Apps that a workspace switches on or off, with their permissions.
- Callbacks for workspace created, member joined and member removed.

### Data isolation

- `Dwarpal.Query` filters and Postgres row-level security through
  `Dwarpal.Tenant`; migration helpers; Oban workers that run inside a workspace.
- Workspace files with local and S3-compatible storage, limits and quotas.

### Security

- Rate limits, failed sign-in lockout, an audit log and telemetry events.

### Host app tooling

- `mix igniter.install dwarpal`, `mix dwarpal.install`, `mix dwarpal.gen.migrations`
  and `mix dwarpal.gen.ui`.
- Screens, components, English and Hindi translations and email wording that
  your app owns after generation; axe-core checks in CI.
- Test helpers (`Dwarpal.TestHelpers`).

### Known limits

- Hindi text is a first draft and needs review by a native speaker.
- Workspaces are found by slug only; subdomain and custom-domain resolution,
  bearer-token sign-in, a shared sign-in host, an audit viewer, a platform
  admin console and re-running the UI generator with a diff are planned.
- The workspace logo is a URL; it is not yet a managed file.
- Rate-limit counters are per node unless you supply a shared store.
