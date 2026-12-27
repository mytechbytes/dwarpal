# Screens and translations

The screens are served by the package: a new app copies none of them, and an
upgrade brings their fixes. You change what you need to.

| To change | Do this |
|---|---|
| The brand colours | `config :dwarpal, brand: [primary:, secondary:, accent:, tertiary:]` |
| Colours, font, logo | `assets/css/theme.css`, `priv/static/images` |
| One screen | `mix dwarpal.eject workspace_members` (see below) |
| The frame around every page | `config :dwarpal, web: [layouts: MyAppWeb.Layouts]` |
| Menu entries | `config :dwarpal, menu: [admin: {M, f, []}, workspace: {M, f, []}]` |
| A check on every LiveView screen | `config :dwarpal, web: [on_mount: [MyAppWeb.FeatureGate]]` |

`mix dwarpal.eject` copies one screen under your app's name and names it in
`dwarpal_routes(screens: [...])`; `--list` shows the names. Upgrades do not
change your copy.

An `on_mount` hook is a module with `on_mount/4`, or `{module, argument}`. It
runs after the person and the workspace are assigned, and `{:halt, socket}`
stops the screen. Pages served by a controller, such as sign-in and the
invitation page, do not run it: use a plug for those.

```elixir
defmodule MyAppWeb.FeatureGate do
  def on_mount(:default, _params, _session, socket) do
    {:cont, socket}
  end
end
```

## Copying all of them

An app can also own every screen. `mix dwarpal.gen.ui` copies them, and
`mix dwarpal.install --copy-ui` does it at install time. After that the code is
yours: edit it freely.

```bash
mix dwarpal.gen.ui
```

## What you get

- **Account:** sign in, register, email link, forgot and reset password,
  confirm email, settings (profile, email, password, linked providers), your
  devices and sessions.
- **Workspaces:** your workspaces, create, dashboard, settings, members,
  invitations, roles, apps. The invitation page works for visitors too.
- **Components:** badge, avatar, card, tabs, dialog, dropdown menu (in
  `MyAppWeb.UIComponents`), and a sign-in-with-provider button list. Button,
  input, select, checkbox, table and toast come from your own `CoreComponents`.
- **Routes:** `dwarpal_routes/0`, from `Dwarpal.Web.Router`, or from
  `MyAppWeb.DwarpalRouter` in an app with copies.
- **Translations:** `priv/gettext` in English and Hindi.
- **Emails:** `MyApp.Emails` and the `emails` Gettext domain.

On a re-run, a file you have not touched is reported as unchanged and left
as-is. A file that now differs from the template — because you edited it, or
because an upgrade changed the template — is shown as a diff (your copy to the
template) and you are asked, one file at a time, whether to overwrite it; answer
`n` to keep yours. `--force` overwrites every changed file without asking, and
where there is no terminal to answer at (CI, a script) an unanswered prompt
keeps your file. `--only screens,components,gettext,emails` limits what is
copied.

The screens expect `<Layouts.app flash={@flash} current_scope={@current_scope}>`
and the `.header`, `.input`, `.button` and `.flash` components that Phoenix 1.8
generates. Replace the sample app's dashboard (one link per enabled app, at
`/w/:slug/<app id>`) with your own at the same route.

## Which page gets which layout

Two kinds of page, on purpose:

| Pages | Layout |
|---|---|
| Sign in, register, magic link, forgot password, reset password, confirm email, two-factor code | a standalone page: the form beside a brand panel (`AuthComponents.auth_page/1`). No sidebar. |
| Account settings, sessions, passkeys, API tokens, workspaces and every workspace screen, the admin console, the invitation page | your application layout, `Layouts.app/1`: the sidebar, the header and the theme toggle. |

## The application layout

`mix dwarpal.gen.ui` does not touch your layout. A fresh Phoenix app has its own
`Layouts.app/1` (a plain header), so the workspace screens are shown inside that.
To use the layout the screens are designed for instead:

```bash
mix dwarpal.gen.layout
```

It writes `components/layouts.ex` (with `Layouts.app/1`, `flash_group/1`,
`theme_toggle/1` and the side navigation) and `components/layouts/root.html.heex`.
Where a file exists and differs you see a diff and are asked first; `--force`
replaces without asking. `mix dwarpal.install` asks the same question
(`--layout` or `--no-layout` answers it for you). The menu follows the mode:
with `tenancy: :none` or `:personal` it is Home and Account; with workspaces it
adds the workspace menu, filtered by what the person may do. The layout includes
the impersonation banner.

## The logo

The screens show `priv/static/images/logo.webp` (the full logo, on light
backgrounds) and `priv/static/images/logo-mark.webp` (the small mark, on a white
tile in the dark sidebar and brand panel). `mix dwarpal.install` and
`mix dwarpal.gen.ui` copy Dwarpal's logo there **only if the files are missing**,
so to use your own, replace the two files: a later run never puts ours back.

## A home page

If your app has no home page template, `mix dwarpal.install` adds a short
introduction (`controllers/page_html/home.html.heex`): the app name, three
sentences on what is ready, and Log in and Register buttons (Workspaces and
Account once signed in). If the home page is still Phoenix's default it asks
before replacing it (`--home` or `--no-home` answers). A home page you wrote is
never touched. Later: `mix dwarpal.gen.ui --only home`.

## Theming

The screens use plain Tailwind v4 with a small set of tokens, kept in
`assets/css/theme.css` (copied by `mix dwarpal.gen.ui`). Import it from
`assets/css/app.css` after Tailwind:

```css
@import "tailwindcss";
@import "./theme.css";
```

Change a token there and every screen follows, in light and dark themes, with no
component edited:

```css
:root {
  --c-primary: oklch(55% 0.2 260);
  --c-on-primary: oklch(99% 0 0);
  --font-sans: "Inter", ui-sans-serif, system-ui, sans-serif;
}
```

Inter is the default font. `mix dwarpal.gen.ui` copies the variable font to
`priv/static/fonts` (with its SIL Open Font License) and `theme.css` declares
it, so nothing is fetched from another site. To use another font, change
`--font-sans`, and delete the `@font-face` rule and the two files.
Keep contrast at 4.5:1 or better between a colour and its `on-` pair: the
accessibility check fails below that.

The signed-in layout has a sidebar that collapses to an icon rail. The choice is
kept in the browser (`localStorage`) and applied before the first paint, so a
refresh keeps it. The script that does this lives in `root.html.heex`.

## Brand colours and logo

```elixir
config :dwarpal,
  brand: [
    primary: "#6d28d9",
    secondary: "#1e1b4b",
    accent: "#d9822b",
    tertiary: "#2e1065",
    logo: "/images/logo.png"
  ]
```

| Colour | Used for | Without it |
| --- | --- | --- |
| `primary` | Buttons, links, the focus ring, emails and error pages | `#17634f` |
| `secondary` | The sidebar's background; its text turns black or white to suit | `#ffffff` |
| `accent` | The admin area's header line and icon | `#d9822b` |
| `tertiary` | The panel beside the sign-in form | `#10312a`, or a shade of `primary` |

### Dark mode

People switch between the system setting, light and dark with the buttons in the
header, on the sign-in pages too; the choice is kept in the browser. Choose the
dark theme's colours with `dark:`, using any of the same four names:

```elixir
config :dwarpal,
  brand: [
    primary: "#6d28d9",
    dark: [primary: "#c4b5fd", secondary: "#141032", tertiary: "#1e1246"]
  ]
```

A dark colour is used as given. Where you give none, `primary`, `accent` and
`tertiary` are adjusted from the light ones, and the sidebar keeps the theme's.

Set any of them. Each is laid over `theme.css`, so nothing else changes. Keep
`primary` dark enough to read as text on white, at 4.5:1 or better. The logo
appears in emails; use a PNG, since many mail programs do not show WebP.

## Emails

Each message goes out as text and as HTML: the logo (or `site: [name:]`), the
wording, the link as a button and your support address. A templates module that
returns its own HTML keeps it. For text only:

```elixir
config :dwarpal, email: [html: false]
```

## Error pages

`Dwarpal.Web.ErrorHTML` has pages for 401, 403, 404, 429, 500 and the rest, in
the person's language. A new install uses it. In an app you already have, name
it in the endpoint's config:

```elixir
config :my_app, MyAppWeb.Endpoint,
  render_errors: [
    formats: [html: Dwarpal.Web.ErrorHTML, json: MyAppWeb.ErrorJSON],
    layout: false
  ]
```

In development Phoenix shows its debug page instead; set `debug_errors: false`
on the endpoint to see these.

## Languages

English and Hindi ship with the screens and the emails. The language of a
request is, in order: the signed-in user's saved language, the browser's
`Accept-Language`, and `profile: [default_locale: ...]`. Only languages in
`profile: [locales: [...]]` are used.

- The `Dwarpal.Locale` plug sets the language for controllers. Put it in the
  `:browser` pipeline after `fetch_current_scope_for_user`.
- The `{Dwarpal.Auth.LiveHooks, :set_locale}` hook does it for LiveViews. Put it
  after the hook that assigns the user.
- Users choose theirs in their settings; a workspace has its own default.

Add a language:

```bash
mix gettext.merge priv/gettext --locale ta
```

Translate the new `.po` files, then list it in config:

```elixir
config :dwarpal, profile: [locales: ["en-IN", "hi-IN", "ta-IN"]]
```

After you change any text, run `mix gettext.extract --merge`.

> The Hindi text is a first draft. Have a native speaker review it before you
> ship.

## Emails

The wording is a module you own, `MyApp.Emails`, which implements
`Dwarpal.Email.Templates`. Each email is a subject and a plain-text body, with
an optional HTML body. It is written in the recipient's language, taken from
their saved locale.

```elixir
config :dwarpal, email: [from: {"MyApp", "no-reply@example.com"}, templates: MyApp.Emails]
```

To add an HTML body, return a third element from a `render/2` clause:

```elixir
def render(:magic_link, %{url: url, name: name}),
  do: {"Your sign-in link", "Sign in: #{url}", "<p>Hi #{name}, <a href=\"#{url}\">sign in</a></p>"}
```

Escape anything that reaches HTML. To start from the default wording instead of
the generated copy, call `Dwarpal.Email.Default` from a final clause for the kinds you
do not change.

## Accessibility

The screens have labelled fields, keyboard-operable controls, a skip link and a
dialog that keeps focus inside. In Dwarpal's own CI, axe-core checks every screen
in light and dark themes and in both languages (`scripts/a11y`). Run the same
check on your own app after you restyle it.

## Layouts and menus

`components/app_shell.ex` holds the frames. `Layouts.app/1` uses
`AppShell.shell/1`, the admin screens `AppShell.admin/1`, and signed-out pages
`AppShell.public/1`.

```elixir
config :dwarpal,
  menu: [
    admin: {MyAppWeb.Nav, :admin, []},         # your entries, after Dwarpal's
    workspace: {MyAppWeb.Nav, :workspace, []},
    style: :flat                               # default :grouped
  ],
  admin: [
    layout: :app,                              # keep admin screens in your frame
    path: "/ops"                               # or false, for no admin screens
  ]
```

A menu function is called with the scope and returns entries:

```elixir
def admin(_scope), do: [%{label: "Reports", icon: "hero-chart-pie", href: "/admin/reports"}]
```

Guard the pages yourself; an entry is only a link. Set `admin: [path:]` in
`config/config.exs`, as the router reads it when it is compiled.

## Screens from the package

This is what `mix dwarpal.install` sets up. To move an app with copied screens
over, delete them and use the package's routes in place of its
`DwarpalRouter`:

```elixir
import Dwarpal.Web.Router
dwarpal_routes()
```

Set up the components as below, and name your layouts module so the screens use
your page frame:

```elixir
config :dwarpal, web: [gettext: MyAppWeb.Gettext, layouts: MyAppWeb.Layouts]
```

Its `app/1` receives `flash`, `current_scope` and the page as `inner_block`.
Without one, the package's frame is used. To replace a single screen with your
own LiveView or controller:

```elixir
dwarpal_routes(screens: [workspace_members: MyAppWeb.MembersLive])
```

## Components from the package

An app can use the components straight from Dwarpal, so an update changes them
with no files to merge. In your web module's `html_helpers`, replace the imports
of `CoreComponents`, `UIComponents` and `Dwarpal.Components` with:

```elixir
use Dwarpal.Web
```

Delete the two copied files, then tell Tailwind and LiveView where the package
is:

```css
/* assets/css/app.css */
@source "../../deps/dwarpal/lib/dwarpal/web";
```

```js
// assets/js/app.js
import {hooks as dwarpalHooks} from "phoenix-colocated/dwarpal"
// new LiveSocket("/live", Socket, {hooks: {...colocatedHooks, ...dwarpalHooks}, ...})
```

Name your Gettext backend so form errors are translated:

```elixir
config :dwarpal, web: [gettext: MyAppWeb.Gettext]
```

To keep your own version of one component, leave it out and define it:
`use Dwarpal.Web, except: [button: 1]`. The package's own components still use
the package's button. Colours and fonts come from your `theme.css` either way.
