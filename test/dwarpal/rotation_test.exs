defmodule Dwarpal.RotationTest do
  # Changes the config, so it runs on its own.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.Accounts.UserTotp
  alias Dwarpal.Crypto
  alias Dwarpal.Crypto.Rotation
  alias Dwarpal.Webhooks.Endpoint

  @old Base.encode64(String.duplicate("o", 32))
  @new Base.encode64(String.duplicate("n", 32))

  defp keys(current, previous \\ []),
    do: put_config(encryption_key: current, previous_encryption_keys: previous)

  # A two-factor secret and a workspace's webhook secret, under the old key.
  defp secrets do
    keys(@old)
    user = confirmed_user_fixture()
    workspace = workspace_fixture()
    totp = TestRepo.insert!(%UserTotp{user_id: user.id, secret: Crypto.encrypt("totp")})

    endpoint =
      TestRepo.insert!(%Endpoint{
        workspace_id: workspace.id,
        url: "https://example.com/hook",
        secret: Crypto.encrypt("hook")
      })

    {totp, endpoint}
  end

  test "an earlier key still reads, and is told apart from the current one" do
    keys(@old)
    blob = Crypto.encrypt("secret")

    keys(@new, [@old])
    assert Crypto.decrypt(blob) == {:ok, "secret"}
    refute Crypto.current?(blob)

    keys(@new)
    assert Crypto.decrypt(blob) == :error
    assert Crypto.decrypt("short") == :error
  end

  test "moves every secret to the current key, once" do
    {totp, endpoint} = secrets()
    keys(@new, [@old])

    assert Rotation.check() == %{moved: 2, current: 0, unreadable: 0}
    assert Rotation.run() == %{moved: 2, current: 0, unreadable: 0}
    assert Rotation.run() == %{moved: 0, current: 2, unreadable: 0}

    keys(@new)
    assert Crypto.decrypt(TestRepo.reload!(totp).secret) == {:ok, "totp"}
    assert Crypto.decrypt(TestRepo.reload!(endpoint).secret) == {:ok, "hook"}
  end

  test "counts what no key fits, and leaves it alone" do
    {totp, _endpoint} = secrets()
    keys(@new)

    assert Rotation.run() == %{moved: 0, current: 0, unreadable: 2}
    assert TestRepo.reload!(totp).secret == totp.secret
  end

  test "the previous keys are masked when the config is printed" do
    keys(@new, [@old])
    printed = Mix.Tasks.Dwarpal.Config.Check.format_config(Dwarpal.Config.get())

    refute printed =~ @old
    refute printed =~ @new
  end
end
