defmodule Mix.Tasks.Dwarpal.Gen.Departments do
  @shortdoc "Copies departments into your app as source you own"

  @moduledoc """
  Departments come with the package (`config :dwarpal, departments: [enabled:
  true]`). This task copies them into your app as source you own and can change
  freely: a
  tree of departments, roles in each with an optional limit on how many people
  hold them, who is in which department, and one manager per person.

      mix dwarpal.gen.departments

  It copies:

    * the context modules and schemas, under your app's namespace
      (`MyApp.Departments`, `MyApp.Departments.Roles`, `MyApp.Departments.Members`
      and `MyApp.Departments.Reporting`), in `lib/my_app/departments*`;
    * the migrations, into `priv/repo/migrations` (four, named
      `..._departments_*`; they need Postgres 15 or later);
    * the screens. An app with copied screens gets the departments list, the
      department pages and the department parts of the members list, routes and
      sidebar. An app on the package's screens gets those that show departments
      copied with `mix dwarpal.eject`, so they use your code;
    * the tests of the context, in `test/my_app/departments`.

  Nothing Dwarpal ships updates this code afterwards, and nothing that already
  exists is replaced without asking: a file that is there and differs is shown as
  a diff and kept unless you answer `y` (see `mix dwarpal.gen.ui`). Running it
  again copies only what is missing.

  It needs workspaces (`tenancy: :workspaces`), since departments belong to one.

  ## Options

    * `--tenancy`, `--app`, `--web` - as for `mix dwarpal.gen.ui`.
    * `--force` - replace changed files without asking.
    * `--migrations-path` - where to copy the migrations.

  ## After copying

  Run `mix ecto.migrate`, then give the roles that may manage departments the
  `departments:manage` permission (the owner has every permission):

      config :dwarpal, roles: [admin: ["members:manage", "departments:manage"]]

  The deepest a tree may go is `config :my_app, MyApp.Departments, max_depth: 8`
  (8 when unset).
  """
  use Mix.Task

  @switches [
    tenancy: :string,
    app: :string,
    web: :string,
    force: :boolean,
    migrations_path: :string
  ]

  @impl Mix.Task
  def run(args) do
    {opts, _argv} = OptionParser.parse!(args, strict: @switches)
    Mix.Task.run("app.config")

    tenancy = tenancy(opts)

    unless Dwarpal.Tenancy.workspaces?(tenancy) do
      Mix.raise("""
      Departments belong to a workspace, and this app uses tenancy: #{inspect(tenancy)}.
      Add workspaces first (`mix dwarpal.install --tenancy workspaces`).
      """)
    end

    shared = Keyword.take(opts, [:tenancy, :app, :web, :force])

    copy_departments(shared)

    Mix.Tasks.Dwarpal.Gen.Migrations.run(
      ["--departments"] ++ to_args(Keyword.take(opts, [:tenancy, :migrations_path]))
    )

    Mix.shell().info("""

    Departments are in your app. Next:

      1. mix ecto.migrate   (needs Postgres 15 or later)
      2. Give the roles that manage departments the "departments:manage"
         permission in `config :dwarpal, roles: [...]`.
      3. If you did not take Dwarpal's layout, add a "Departments" link to your
         navigation (it goes to the /departments page).
      4. mix gettext.extract --merge
    """)

    :ok
  end

  # An app with copied screens gets the department screens with them. One on the
  # package's screens gets the code, and ejects the screens that name it, so
  # they use its copy.
  @screens ~w(workspace_departments workspace_department_form workspace_department_show
              workspace_members user_settings)

  defp copy_departments(shared) do
    names = Mix.Tasks.Dwarpal.Gen.Ui.names(shared)

    if File.exists?("lib/#{Macro.underscore(names.web_module)}/dwarpal_router.ex") do
      Mix.Tasks.Dwarpal.Gen.Ui.run(
        ["--only", "screens,departments", "--departments"] ++ to_args(shared)
      )
    else
      Mix.Tasks.Dwarpal.Gen.Ui.run(["--only", "departments", "--departments"] ++ to_args(shared))
      Mix.Tasks.Dwarpal.Eject.run(@screens ++ to_args(Keyword.take(shared, [:app, :web, :force])))
    end
  end

  defp tenancy(opts) do
    case opts[:tenancy] do
      nil -> Dwarpal.Tenancy.configured()
      value -> Dwarpal.Tenancy.parse!(value)
    end
  rescue
    error in ArgumentError -> Mix.raise(error.message)
  end

  defp to_args(opts) do
    Enum.flat_map(opts, fn
      {key, true} -> ["--#{dash(key)}"]
      {_key, false} -> []
      {key, value} -> ["--#{dash(key)}", to_string(value)]
    end)
  end

  defp dash(key), do: key |> to_string() |> String.replace("_", "-")
end
