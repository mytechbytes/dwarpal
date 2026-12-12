defmodule Mix.Tasks.Dwarpal.ServiceTokenTest do
  # Not async: writes rows, toggles a runtime setting, and uses the Mix shell.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers

  alias Dwarpal.ServiceTokens
  alias Mix.Tasks.Dwarpal.ServiceToken, as: Task

  @key "2qbKhVXjxYdZCvNfJHa3A2b/u7AqomTXX8lRD/PsxIk="

  setup do
    put_config(token_signing_secret: @key)
    Dwarpal.Settings.put("service_tokens.enabled", true)
    Mix.shell(Mix.Shell.Process)

    on_exit(fn ->
      Mix.shell(Mix.Shell.IO)
      Dwarpal.Settings.reset()
    end)

    :ok
  end

  test "create prints the raw token once and stores it" do
    Task.run(["create", "worker"])
    assert_received {:mix_shell, :info, [out]}
    assert out =~ ~s(service token "worker")
    assert out =~ "Never expires."
    assert out =~ "dws_"

    [raw] = Regex.run(~r/dws_\S+/, out)
    assert {:ok, token, _scopes} = ServiceTokens.authenticate(raw)
    assert token.name == "worker"
  end

  test "create honours --scopes and --expires-in-days" do
    Task.run([
      "create",
      "worker",
      "--scopes",
      "reports:read,reports:write",
      "--expires-in-days",
      "30"
    ])

    assert_received {:mix_shell, :info, [out]}
    assert out =~ "Expires "

    [raw] = Regex.run(~r/dws_\S+/, out)
    assert {:ok, _token, scopes} = ServiceTokens.authenticate(raw)
    assert MapSet.equal?(scopes, MapSet.new(["reports:read", "reports:write"]))
  end

  test "create refuses while the feature is off" do
    Dwarpal.Settings.put("service_tokens.enabled", false)

    assert_raise Mix.Error, ~r/service tokens are off/, fn ->
      Task.run(["create", "worker"])
    end
  end

  test "list shows the tokens, or a message when there are none" do
    Task.run(["list"])
    assert_received {:mix_shell, :info, ["No service tokens."]}

    {:ok, {token, _raw}} = ServiceTokens.create_token("worker")
    Task.run(["list"])
    assert_received {:mix_shell, :info, [out]}
    assert out =~ "worker"
    assert out =~ token.id
  end

  test "revoke removes a token by id" do
    {:ok, {token, raw}} = ServiceTokens.create_token("worker")

    Task.run(["revoke", token.id])
    assert_received {:mix_shell, :info, [out]}
    assert out =~ "Revoked service token"
    assert ServiceTokens.authenticate(raw) == :error
  end

  test "revoke of an unknown id raises" do
    assert_raise Mix.Error, ~r/no service token/, fn ->
      Task.run(["revoke", Ecto.UUID.generate()])
    end
  end

  test "shows usage for unknown arguments" do
    assert_raise Mix.Error, ~r/Usage:/, fn -> Task.run(["frobnicate"]) end
  end
end
