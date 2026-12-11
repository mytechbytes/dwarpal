# Changelog

All notable changes are listed here. Dwarpal follows
[semantic versioning](https://semver.org). Anything you must do when upgrading
is under **Upgrade notes**.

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
