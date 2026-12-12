defmodule Dwarpal.ServiceTokensTest do
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers

  alias Dwarpal.{ServiceToken, ServiceTokens}

  @key "2qbKhVXjxYdZCvNfJHa3A2b/u7AqomTXX8lRD/PsxIk="

  setup do
    put_config(token_signing_secret: @key)
    on_exit(&Dwarpal.Settings.reset/0)
    :ok
  end

  defp repo, do: Dwarpal.Config.get(:repo)

  describe "enabled?/0" do
    test "tracks the setting and the signing secret" do
      Dwarpal.Settings.put("service_tokens.enabled", true)
      assert ServiceTokens.enabled?()

      Dwarpal.Settings.put("service_tokens.enabled", false)
      refute ServiceTokens.enabled?()
    end

    test "stays off without a signing secret" do
      put_config(token_signing_secret: nil)
      Dwarpal.Settings.put("service_tokens.enabled", true)
      refute ServiceTokens.enabled?()
    end
  end

  describe "create_token/2" do
    test "returns a dws_-prefixed raw token that authenticates with its scopes" do
      {:ok, {token, raw}} =
        ServiceTokens.create_token("worker", %{scopes: ["reports:read"]})

      assert token.name == "worker"
      assert String.starts_with?(raw, "dws_")
      assert {:ok, %ServiceToken{id: id}, scopes} = ServiceTokens.authenticate(raw)
      assert id == token.id
      assert MapSet.member?(scopes, "reports:read")
    end

    test "stores only a hash, never the raw value" do
      {:ok, {token, raw}} = ServiceTokens.create_token("worker")
      stored = repo().get(ServiceToken, token.id)

      refute stored.hashed_token == raw
      assert stored.hashed_token == :crypto.hash(:sha256, raw)
    end

    test "never expires without expires_in_days" do
      {:ok, {token, _raw}} = ServiceTokens.create_token("worker")
      assert token.expires_at == nil
    end

    test "sets an expiry from expires_in_days" do
      {:ok, {token, _raw}} = ServiceTokens.create_token("worker", %{expires_in_days: 30})
      assert token.expires_at != nil
      assert DateTime.compare(token.expires_at, DateTime.utc_now()) == :gt
    end

    test "* grants full access" do
      {:ok, {_token, raw}} = ServiceTokens.create_token("worker", %{scopes: ["*"]})
      assert {:ok, %ServiceToken{}, :all} = ServiceTokens.authenticate(raw)
    end

    test "requires a name" do
      assert {:error, changeset} = ServiceTokens.create_token("")
      assert %{name: _} = errors_on(changeset)
    end
  end

  describe "authenticate/1" do
    test "rejects an unknown token" do
      assert ServiceTokens.authenticate("dws_nope") == :error
    end

    test "rejects a non-service bearer" do
      assert ServiceTokens.authenticate("dwp_something") == :error
    end

    test "rejects an expired token" do
      {:ok, {token, raw}} = ServiceTokens.create_token("worker", %{expires_in_days: 1})
      past = DateTime.add(DateTime.utc_now(), -60, :second) |> DateTime.truncate(:second)

      repo().update_all(from(t in ServiceToken, where: t.id == ^token.id),
        set: [expires_at: past]
      )

      assert ServiceTokens.authenticate(raw) == :error
    end

    test "touches last_used_at" do
      {:ok, {token, raw}} = ServiceTokens.create_token("worker")
      assert repo().get(ServiceToken, token.id).last_used_at == nil

      ServiceTokens.authenticate(raw)
      assert repo().get(ServiceToken, token.id).last_used_at != nil
    end
  end

  describe "list_tokens/0 and revoke_token/1" do
    test "lists tokens and revokes by id" do
      {:ok, {a, _}} = ServiceTokens.create_token("a")
      {:ok, {b, raw_b}} = ServiceTokens.create_token("b")

      assert Enum.map(ServiceTokens.list_tokens(), & &1.id) |> Enum.sort() ==
               Enum.sort([a.id, b.id])

      assert {:ok, %ServiceToken{}} = ServiceTokens.revoke_token(b.id)
      assert ServiceTokens.authenticate(raw_b) == :error
      assert Enum.map(ServiceTokens.list_tokens(), & &1.id) == [a.id]
    end

    test "revoke of an unknown id is an error" do
      assert ServiceTokens.revoke_token(Ecto.UUID.generate()) == :error
      assert ServiceTokens.revoke_token("not-a-uuid") == :error
    end
  end
end
