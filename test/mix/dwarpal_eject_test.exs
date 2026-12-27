defmodule Mix.Tasks.Dwarpal.EjectTest do
  # Changes the working directory and the Mix shell, so it runs on its own.
  use ExUnit.Case, async: false

  alias Mix.Tasks.Dwarpal.Eject

  @router """
  defmodule ShopWeb.Router do
    dwarpal_routes()
  end
  """

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)

    dir = Path.join(System.tmp_dir!(), "dwarpal_eject_#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(dir, "lib/shop_web"))
    File.write!(Path.join(dir, "lib/shop_web/router.ex"), @router)
    on_exit(fn -> File.rm_rf!(dir) end)
    %{dir: dir}
  end

  defp eject(dir, args), do: File.cd!(dir, fn -> Eject.run(args ++ ["--app", "Shop"]) end)
  defp read(dir, path), do: File.read!(Path.join(dir, path))

  test "copies a screen under the app's name and routes to it", %{dir: dir} do
    eject(dir, ["workspace.members"])

    copy = read(dir, "lib/shop_web/live/workspace_live/members.ex")
    assert copy =~ "defmodule ShopWeb.WorkspaceLive.Members do"
    assert copy =~ "use Dwarpal.Web, :live_view"
    refute copy =~ "Dwarpal.Web.WorkspaceLive.Members"

    assert read(dir, "lib/shop_web/router.ex") =~
             "dwarpal_routes(screens: [workspace_members: ShopWeb.WorkspaceLive.Members])"
  end

  test "brings a controller's HTML module and templates", %{dir: dir} do
    eject(dir, ["invitation"])

    assert read(dir, "lib/shop_web/controllers/invitation_controller.ex") =~
             "defmodule ShopWeb.InvitationController do"

    assert read(dir, "lib/shop_web/controllers/invitation_html.ex") =~
             "defmodule ShopWeb.InvitationHTML do"

    assert File.exists?(Path.join(dir, "lib/shop_web/controllers/invitation_html/show.html.heex"))
  end

  test "keeps a copy that is there unless forced, and routes it once", %{dir: dir} do
    eject(dir, ["user_login"])
    path = "lib/shop_web/live/user_live/login.ex"
    File.write!(Path.join(dir, path), "# mine\n")

    eject(dir, ["user_login"])
    assert read(dir, path) == "# mine\n"
    assert length(String.split(read(dir, "lib/shop_web/router.ex"), "user_login:")) == 2

    eject(dir, ["user_login", "--force"])
    assert read(dir, path) =~ "defmodule ShopWeb.UserLive.Login do"
  end

  test "every screen the router knows by name can be ejected" do
    Eject.run(["--list"])
    listed = collect([])

    routed = Enum.map(Dwarpal.Web.Router.screens(), &Dwarpal.Web.Router.screen_name/1)

    for name <- routed, do: assert(Atom.to_string(name) in listed, "#{name} is not listed")
  end

  defp collect(names) do
    receive do
      {:mix_shell, :info, [name]} -> collect([name | names])
    after
      0 -> names
    end
  end

  test "says so for a name it does not have", %{dir: dir} do
    assert_raise Mix.Error, ~r/No screen named nope/, fn -> eject(dir, ["nope"]) end
    assert_raise Mix.Error, ~r/Name a screen/, fn -> eject(dir, []) end
  end

  test "adds to the router call in each of its forms" do
    for {call, expected} <- [
          {"dwarpal_routes()", "dwarpal_routes(screens: [a: B])"},
          {"dwarpal_routes(:none)", "dwarpal_routes(:none, screens: [a: B])"},
          {"dwarpal_routes(screens: [c: D])", "dwarpal_routes(screens: [a: B, c: D])"}
        ] do
      assert Eject.add_screen(call, "a: B") == {:ok, expected}
    end

    assert Eject.add_screen("nothing here", "a: B") == :error
  end
end
