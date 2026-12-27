defmodule Mix.Tasks.Dwarpal.Gen.UiDryRunTest do
  # Changes the working directory, so it runs on its own.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  setup do
    dir = Path.join(System.tmp_dir!(), "dwarpal_dry_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    %{dir: dir}
  end

  defp run(dir, extra) do
    args = ["--app", "Shop", "--only", "emails"] ++ extra
    capture_io(fn -> File.cd!(dir, fn -> Mix.Tasks.Dwarpal.Gen.Ui.run(args) end) end)
  end

  test "says what it would create and what differs, and writes nothing", %{dir: dir} do
    out = run(dir, ["--dry-run"])
    assert out =~ "would create lib/shop/emails.ex"
    assert File.ls!(dir) == []

    run(dir, [])
    assert run(dir, ["--dry-run"]) =~ "Nothing was written. 0 to create, 0 changed"

    path = Path.join(dir, "lib/shop/emails.ex")
    File.write!(path, "# mine\n")
    out = run(dir, ["--dry-run"])
    assert out =~ "lib/shop/emails.ex differs"
    assert out =~ "- # mine"
    assert File.read!(path) == "# mine\n"
  end
end
