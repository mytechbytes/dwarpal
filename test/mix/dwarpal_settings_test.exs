defmodule Mix.Tasks.Dwarpal.SettingsTest do
  # Not async: writes runtime settings and uses the Mix shell.
  use Dwarpal.DataCase, async: false

  alias Dwarpal.Settings
  alias Dwarpal.Settings.Setting
  alias Mix.Tasks.Dwarpal.Settings, as: Task

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
    :ok
  end

  test "lists every key with its value and source" do
    Task.run(["list"])
    assert_received {:mix_shell, :info, [out]}
    assert out =~ "audit.store_ip"
    assert out =~ "sign_in.google"
    assert out =~ "(default)"
  end

  test "no arguments lists as well" do
    Task.run([])
    assert_received {:mix_shell, :info, [out]}
    assert out =~ "lockout.max_attempts"
  end

  test "set writes a boolean override" do
    Task.run(["set", "audit.store_ip", "false"])
    assert_received {:mix_shell, :info, ["set audit.store_ip = false"]}
    assert Settings.get("audit.store_ip") == false
  end

  test "set writes a positive-integer override" do
    Task.run(["set", "lockout.max_attempts", "10"])
    assert_received {:mix_shell, :info, ["set lockout.max_attempts = 10"]}
    assert Settings.get("lockout.max_attempts") == 10
  end

  test "unset removes an override and reports the config default" do
    Settings.put("audit.store_ip", false)

    Task.run(["unset", "audit.store_ip"])
    assert_received {:mix_shell, :info, [out]}
    assert out =~ "unset audit.store_ip"
    assert Settings.get("audit.store_ip") == Dwarpal.Config.get([:audit, :store_ip])
  end

  test "set refuses a value of the wrong type and writes nothing" do
    assert_raise Mix.Error, ~r/not a valid value/, fn ->
      Task.run(["set", "audit.store_ip", "maybe"])
    end

    assert TestRepo.aggregate(Setting, :count) == 0
  end

  test "set refuses an integer key given a non-integer" do
    assert_raise Mix.Error, ~r/not a valid value/, fn ->
      Task.run(["set", "lockout.max_attempts", "lots"])
    end
  end

  test "refuses an unknown key" do
    assert_raise Mix.Error, ~r/unknown setting/, fn ->
      Task.run(["set", "does.not.exist", "true"])
    end
  end

  test "shows usage for unknown arguments" do
    assert_raise Mix.Error, ~r/Usage:/, fn -> Task.run(["frobnicate"]) end
  end
end
