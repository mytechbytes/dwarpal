defmodule Dwarpal.DoctorTest do
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.Accounts.UserTotp
  alias Dwarpal.Doctor

  defp finding(check) do
    {^check, status, message} = List.keyfind(Doctor.run(), check, 0)
    {status, message}
  end

  test "names a table with a workspace_id and no row-level security" do
    assert {:ok, _} = finding("Row-level security")

    TestRepo.query!("CREATE TABLE doctor_open (workspace_id uuid)")
    assert {:error, message} = finding("Row-level security")
    assert message =~ "public.doctor_open"
  end

  test "says when the database role skips row-level security, or nothing asks for it" do
    put_config(rls: [enabled: false])
    assert {:warning, message} = finding("Database role")
    assert message =~ "rls"

    put_config(rls: [enabled: true])
    {status, _} = finding("Database role")
    assert status in [:ok, :error]

    put_config(tenancy: :none, rls: [enabled: false])
    assert {:skipped, _} = finding("Database role")
    assert {:skipped, _} = finding("Row-level security")
  end

  test "reports the state of the encryption key and the stored secrets" do
    put_config(encryption_key: nil)
    assert {:warning, _} = finding("Encryption key")

    old = Base.encode64(String.duplicate("o", 32))
    new = Base.encode64(String.duplicate("n", 32))
    put_config(encryption_key: old)
    user = confirmed_user_fixture()
    TestRepo.insert!(%UserTotp{user_id: user.id, secret: Dwarpal.Crypto.encrypt("x")})
    assert {:ok, _} = finding("Encryption key")

    put_config(encryption_key: new, previous_encryption_keys: [old])
    assert {:warning, message} = finding("Encryption key")
    assert message =~ "mix dwarpal.encryption.rotate"

    put_config(encryption_key: new, previous_encryption_keys: [])
    assert {:error, _} = finding("Encryption key")
  end

  test "looks for the client address plug outside comments" do
    assert Doctor.uses_client_ip?("    Dwarpal.Plug.ClientIP.init(trusted: [:private])\n")
    assert Doctor.uses_client_ip?("  plug Dwarpal.Plug.ClientIP\n")
    refute Doctor.uses_client_ip?("  # See `Dwarpal.Plug.ClientIP`.\n")
  end

  test "checks the mailer, and every check answers" do
    assert {:ok, _} = finding("Email")
    put_config(mailer: nil)
    assert {:error, _} = finding("Email")

    for {_check, status, message} <- Doctor.run() do
      assert status in [:ok, :warning, :error, :skipped]
      assert is_binary(message)
    end
  end
end
