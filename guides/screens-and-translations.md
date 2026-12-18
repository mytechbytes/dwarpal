# Screens and translations

`mix dwarpal.gen.ui` copies the screens into your app. After that the code is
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
- **Routes:** `MyAppWeb.DwarpalRouter.dwarpal_routes/0`, a macro in your app.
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
