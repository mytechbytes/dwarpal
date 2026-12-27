defmodule Mix.Tasks.Dwarpal.Gen.Layout do
  @shortdoc "Replaces the application layout with Dwarpal's"

  @moduledoc """
  Replaces your application layout with the one the screens are designed for:
  a sidebar with the workspace menu, a header with the account links and the
  theme toggle, and the root document that loads the theme.

      mix dwarpal.gen.layout

  It writes three files into your app:

    * `lib/my_app_web/components/layouts.ex`: the `Layouts` module, with
      `Layouts.app/1` (the page shell every signed-in screen uses),
      `flash_group/1` and `theme_toggle/1`.
    * `lib/my_app_web/components/app_shell.ex`: the frame behind the app, admin
      and signed-out layouts (also copied by `mix dwarpal.gen.ui`).
    * `lib/my_app_web/components/layouts/root.html.heex`: the HTML document.

  The workspace screens (members, invitations, roles, settings and the rest)
  all render inside `Layouts.app/1`. The sign-in, sign-up, forgot-password,
  reset-password, confirm-email and magic-link pages are standalone pages with
  their own shell (`AuthComponents.auth_page/1`), so they do not get the sidebar.

  Your layout is yours. Where a file already exists and differs, you see a diff
  and are asked before it is replaced; with `--force` it is replaced without
  asking. Nothing is changed behind your back. If you changed the old layout, a
  copy is worth keeping: commit first, or copy it aside.

  The layout uses the components `mix dwarpal.gen.ui` copies (the sidebar, the
  logo, the buttons), so run that first if you have not.

  ## Options

    * `--force` - replace the files without asking.
    * `--tenancy` - `none`, `personal` or `workspaces`; see `mix dwarpal.gen.ui`.
    * `--app` and `--web` - your app and web module names; see `mix dwarpal.gen.ui`.

  The logo is `priv/static/images/logo.webp` (and `logo-mark.webp`): replace those
  files with your own.
  """
  use Mix.Task

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("dwarpal.gen.ui", ["--only", "layout" | args])
  end
end
