defmodule Mix.Tasks.Dwarpal.InstallTest do
  use ExUnit.Case, async: true

  import Igniter.Test

  defp install(igniter, args \\ []), do: Igniter.compose_task(igniter, "dwarpal.install", args)

  # A project made the way `mix phx.new` makes one, with the generated test
  # repo and endpoint names.
  setup_all do
    %{project: phx_test_project()}
  end

  test "sets the config", %{project: project} do
    igniter = install(project)

    diff = diff(igniter, only: "config/config.exs")
    assert diff =~ "config :dwarpal"
    assert diff =~ "repo: Test.Repo"
    assert diff =~ "endpoint: TestWeb.Endpoint"
    assert diff =~ "mailer: Test.Mailer"
    assert diff =~ "pubsub: Test.PubSub"
    assert diff =~ ~s(from: {"Test", "no-reply@example.com"})
  end

  test "copies every migration under the app's repo", %{project: project} do
    igniter = install(project)

    created =
      igniter.rewrite
      |> Rewrite.sources()
      |> Enum.map(& &1.path)
      |> Enum.filter(&String.starts_with?(&1, "priv/repo/migrations/"))

    assert length(created) == length(Dwarpal.Migrations.files())
    assert Enum.any?(created, &String.ends_with?(&1, "_dwarpal_v1_create_accounts.exs"))

    path = Enum.find(created, &String.ends_with?(&1, "_dwarpal_v1_create_accounts.exs"))
    source = Rewrite.source!(igniter.rewrite, path)

    assert Rewrite.Source.get(source, :content) =~
             "defmodule Test.Repo.Migrations.DwarpalV1CreateAccounts"
  end

  test "patches the router", %{project: project} do
    igniter = install(project)

    router =
      igniter.rewrite |> Rewrite.source!("lib/test_web/router.ex") |> Rewrite.Source.get(:content)

    for line <- [
          "import Dwarpal.Auth",
          "import Dwarpal.Workspaces.Plugs",
          "import TestWeb.DwarpalRouter",
          "dwarpal_routes()"
        ] do
      assert router =~ line
    end

    assert router =~ ~r/plug[ (]:?fetch_current_scope_for_user/
    assert router =~ ~r/plug[ (]Dwarpal\.Locale/

    # The routes come before the app's own scopes.
    {routes_at, _} = :binary.match(router, "dwarpal_routes()")
    {scope_at, _} = :binary.match(router, "scope ")
    assert routes_at < scope_at
  end

  test "asks for the screens to be generated with the app's names", %{project: project} do
    igniter = install(project)
    assert_has_task(igniter, "dwarpal.gen.ui", ["--app", "Test", "--web", "TestWeb"])
  end

  test "--no-ui leaves the screens out", %{project: project} do
    igniter = install(project, ["--no-ui"])
    refute Enum.any?(igniter.tasks, fn {task, _args} -> task == "dwarpal.gen.ui" end)
  end

  test "says what to do next", %{project: project} do
    igniter = install(project)
    assert_has_notice(igniter, &(&1 =~ "mix ecto.migrate"))
  end

  test "changes nothing when run again", %{project: project} do
    applied = project |> install() |> apply_igniter!()
    again = install(applied)

    assert_unchanged(again, ["config/config.exs", "lib/test_web/router.ex"])

    migrations = fn igniter ->
      igniter.rewrite
      |> Rewrite.sources()
      |> Enum.map(& &1.path)
      |> Enum.filter(&String.contains?(&1, "_dwarpal_"))
      |> Enum.sort()
    end

    # Nothing new is written beside what the first run already put on disk.
    assert migrations.(again) == migrations.(applied)
  end

  test "warns instead of failing when there is no router" do
    igniter = test_project() |> install(["--no-ui"])
    assert_has_warning(igniter, &(&1 =~ "No Phoenix router found"))
  end
end
