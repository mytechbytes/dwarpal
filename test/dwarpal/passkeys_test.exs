defmodule Dwarpal.PasskeysTest do
  # async: false — sets the global passkeys config (enable flag, rp_id, origin,
  # and the ceremony-verification stubs).
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.Passkeys
  alias Dwarpal.Accounts.Passkey

  @cose %{1 => 2, 3 => -7, -1 => 1, -2 => "x", -3 => "y"}

  setup do
    put_config(
      passkeys: [
        enabled: true,
        rp_id: "localhost",
        origin: "http://localhost:4000",
        register_verify: fn _att, _client, _challenge -> Process.get(:wax_register) end,
        authenticate_verify: fn _id, _a, _s, _c, _ch, _creds -> Process.get(:wax_auth) end
      ]
    )

    %{user: confirmed_user_fixture()}
  end

  # A fully-populated authenticator-data struct (Wax enforces every field).
  defp auth_data(sign_count, attested \\ nil) do
    %Wax.AuthenticatorData{
      rp_id_hash: <<0::256>>,
      flag_user_present: true,
      flag_user_verified: true,
      flag_backup_eligible: false,
      flag_credential_backed_up: false,
      flag_attested_credential_data: attested != nil,
      flag_extension_data_included: false,
      sign_count: sign_count,
      attested_credential_data: attested,
      extensions: nil,
      raw_bytes: <<>>
    }
  end

  # Stub the registration ceremony to yield a credential.
  defp stub_register(credential_id, cose \\ @cose, sign_count \\ 0) do
    attested = %Wax.AttestedCredentialData{
      credential_id: credential_id,
      credential_public_key: cose,
      aaguid: <<0::128>>
    }

    Process.put(:wax_register, {:ok, {auth_data(sign_count, attested), {:none, nil, nil}}})
  end

  defp stub_authenticate(sign_count) do
    Process.put(:wax_auth, {:ok, auth_data(sign_count)})
  end

  defp register!(user, credential_id, label) do
    stub_register(credential_id)
    {:ok, passkey} = Passkeys.register(user, response(), challenge(), label)
    passkey
  end

  # A well-formed (base64url) response; its bytes are ignored by the stub.
  defp response, do: %{"attestationObject" => b64("att"), "clientDataJSON" => b64("client")}

  defp auth_response(credential_id) do
    %{
      "credentialId" => b64(credential_id),
      "authenticatorData" => b64("auth"),
      "signature" => b64("sig"),
      "clientDataJSON" => b64("client")
    }
  end

  defp challenge do
    %Wax.Challenge{
      type: :attestation,
      bytes: "c",
      rp_id: "localhost",
      origin: "http://localhost:4000",
      issued_at: System.system_time(:second)
    }
  end

  defp b64(s), do: Base.url_encode64(s, padding: false)

  describe "redeem_login_token/2" do
    test "works once", %{user: user} do
      secret = String.duplicate("k", 64)
      token = Phoenix.Token.sign(secret, "passkey login", user.id)

      assert Passkeys.redeem_login_token(secret, token) == {:ok, user.id}
      assert Passkeys.redeem_login_token(secret, token) == :error
      assert Passkeys.redeem_login_token(secret, "not a token") == :error
    end
  end

  describe "the passkey login token's lifetime" do
    test "comes from the config", %{user: user} do
      secret = String.duplicate("k", 64)
      at = System.system_time(:second) - 120
      token = Phoenix.Token.sign(secret, "passkey login", user.id, signed_at: at)

      assert Passkeys.redeem_login_token(secret, token) == :error

      Dwarpal.ConfigHelpers.put_config(tokens: [passkey_login_ttl_seconds: 300])
      assert Passkeys.redeem_login_token(secret, token) == {:ok, user.id}
    end
  end

  describe "enabled?/0" do
    test "true when the flag is on and rp_id/origin are set" do
      assert Passkeys.enabled?()
    end

    test "false when the flag is off" do
      put_config(passkeys: [enabled: false, rp_id: "localhost", origin: "http://localhost:4000"])
      refute Passkeys.enabled?()
    end

    test "false when rp_id is unset" do
      put_config(passkeys: [enabled: true, rp_id: nil, origin: "http://localhost:4000"])
      refute Passkeys.enabled?()
    end
  end

  describe "registration_options/2" do
    test "builds a challenge and client options", %{user: user} do
      {challenge, options} = Passkeys.registration_options(user)

      assert %Wax.Challenge{} = challenge
      assert options["challenge"] == Base.url_encode64(challenge.bytes, padding: false)
      assert options["rp"]["id"] == "localhost"
      assert options["user"]["id"] == Base.url_encode64(user.id, padding: false)
      assert options["user"]["name"] == user.email
      assert options["attestation"] == "none"
      assert %{"type" => "public-key", "alg" => -7} in options["pubKeyCredParams"]
      assert options["excludeCredentials"] == []
    end

    test "lists existing passkeys under excludeCredentials", %{user: user} do
      register!(user, "cred-1", "Laptop")
      {_challenge, options} = Passkeys.registration_options(user)

      assert [%{"type" => "public-key", "id" => id}] = options["excludeCredentials"]
      assert id == Base.url_encode64("cred-1", padding: false)
    end
  end

  describe "register/4" do
    test "stores a verified passkey", %{user: user} do
      stub_register("cred-1")
      assert {:ok, passkey} = Passkeys.register(user, response(), challenge(), "Laptop")

      assert passkey.credential_id == "cred-1"
      assert passkey.label == "Laptop"
      assert Passkey.cose_key(passkey) == @cose
      assert [^passkey] = Passkeys.list(user)
    end

    test "refuses a response that does not verify", %{user: user} do
      Process.put(:wax_register, {:error, %RuntimeError{message: "bad"}})
      assert Passkeys.register(user, response(), challenge(), "Laptop") == {:error, :invalid}
    end

    test "refuses a malformed response", %{user: user} do
      stub_register("cred-1")
      bad = %{"attestationObject" => "!!!", "clientDataJSON" => "!!!"}
      assert Passkeys.register(user, bad, challenge(), "Laptop") == {:error, :invalid}
    end

    test "refuses a credential already registered", %{user: user} do
      register!(user, "cred-1", "Laptop")
      stub_register("cred-1")

      assert {:error, %Ecto.Changeset{}} =
               Passkeys.register(user, response(), challenge(), "Again")
    end
  end

  describe "list/any?/delete" do
    test "lists, reports and removes", %{user: user} do
      a = register!(user, "cred-1", "Laptop")
      b = register!(user, "cred-2", "Phone")

      assert Passkeys.any?(user)
      assert Enum.map(Passkeys.list(user), & &1.id) |> Enum.sort() == Enum.sort([a.id, b.id])

      assert Passkeys.delete(user, a.id) == :ok
      assert Enum.map(Passkeys.list(user), & &1.id) == [b.id]
    end

    test "deleting another user's passkey changes nothing", %{user: user} do
      other = confirmed_user_fixture()
      theirs = register!(other, "cred-x", "Theirs")

      assert Passkeys.delete(user, theirs.id) == :ok
      assert [_] = Passkeys.list(other)
    end
  end

  describe "authentication_options/1" do
    test "names the user's passkeys", %{user: user} do
      register!(user, "cred-1", "Laptop")
      assert {:ok, %Wax.Challenge{}, options} = Passkeys.authentication_options(user)

      assert options["rpId"] == "localhost"
      assert [%{"id" => id}] = options["allowCredentials"]
      assert id == Base.url_encode64("cred-1", padding: false)
    end

    test "errors when the user has no passkeys", %{user: user} do
      assert Passkeys.authentication_options(user) == {:error, :no_passkeys}
    end
  end

  describe "authenticate/3" do
    test "verifies and advances the signature counter", %{user: user} do
      register!(user, "cred-1", "Laptop")
      stub_authenticate(5)

      assert {:ok, passkey} = Passkeys.authenticate(user, auth_response("cred-1"), challenge())
      assert passkey.credential_id == "cred-1"
      assert passkey.sign_count == 5
      assert passkey.last_used_at
    end

    test "keeps the higher counter if the authenticator reports a lower one", %{user: user} do
      register!(user, "cred-1", "Laptop")
      stub_authenticate(9)
      {:ok, _} = Passkeys.authenticate(user, auth_response("cred-1"), challenge())

      stub_authenticate(3)
      {:ok, passkey} = Passkeys.authenticate(user, auth_response("cred-1"), challenge())
      assert passkey.sign_count == 9
    end

    test "refuses an unknown credential", %{user: user} do
      register!(user, "cred-1", "Laptop")
      stub_authenticate(1)
      assert Passkeys.authenticate(user, auth_response("nope"), challenge()) == {:error, :invalid}
    end

    test "refuses an assertion that does not verify", %{user: user} do
      register!(user, "cred-1", "Laptop")
      Process.put(:wax_auth, {:error, %RuntimeError{message: "bad"}})

      assert Passkeys.authenticate(user, auth_response("cred-1"), challenge()) ==
               {:error, :invalid}
    end
  end
end
