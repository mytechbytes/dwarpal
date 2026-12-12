defmodule Dwarpal.ApiTokensTest do
  use Dwarpal.DataCase, async: false

  import Dwarpal.TestHelpers
  import Dwarpal.ConfigHelpers

  alias Dwarpal.ApiTokens
  alias Dwarpal.Accounts.ApiToken

  @key "2qbKhVXjxYdZCvNfJHa3A2b/u7AqomTXX8lRD/PsxIk="

  setup do
    put_config(token_signing_secret: @key)
    %{user: confirmed_user_fixture()}
  end

  defp repo, do: Dwarpal.Config.get(:repo)

  describe "access and refresh tokens (AT-02)" do
    test "issue_pair signs an access token and stores a refresh token", %{user: user} do
      pair = ApiTokens.issue_pair(user)

      assert {:ok, %{user_id: id, scopes: ["*"]}} = ApiTokens.verify_access(pair.access)
      assert id == user.id
      assert {:ok, %{id: ^id}, :all} = ApiTokens.authenticate(pair.access)
    end

    test "verify_access rejects a token signed with another secret", %{user: user} do
      pair = ApiTokens.issue_pair(user)
      put_config(token_signing_secret: Base.encode64(:crypto.strong_rand_bytes(32)))

      assert ApiTokens.verify_access(pair.access) == :error
    end

    test "refresh rotates the token and issues a new pair", %{user: user} do
      pair = ApiTokens.issue_pair(user)

      assert {:ok, new_pair} = ApiTokens.refresh(pair.refresh)
      assert {:ok, _} = ApiTokens.verify_access(new_pair.access)
      # the old refresh token no longer works
      assert ApiTokens.refresh(pair.refresh) == :error
    end

    test "refresh rejects an unknown token" do
      assert ApiTokens.refresh("dwp_nope") == :error
    end
  end

  describe "personal tokens (TK-01)" do
    test "create returns a dwp_-prefixed raw token that authenticates", %{user: user} do
      {:ok, {token, raw}} =
        ApiTokens.create_personal_token(user, %{name: "CI", scopes: ["reports:read"]})

      assert token.kind == "personal"
      assert String.starts_with?(raw, "dwp_")
      assert {:ok, %{id: uid}, scopes} = ApiTokens.authenticate(raw)
      assert uid == user.id
      assert MapSet.member?(scopes, "reports:read")
    end

    test "the raw value is not recoverable from the row", %{user: user} do
      {:ok, {_token, raw}} = ApiTokens.create_personal_token(user)
      [row] = ApiTokens.list_personal_tokens(user)

      refute row.hashed_token == raw
      assert row.hashed_token == :crypto.hash(:sha256, raw)
    end

    test "list and revoke", %{user: user} do
      {:ok, {token, raw}} = ApiTokens.create_personal_token(user, %{name: "laptop"})
      assert [listed] = ApiTokens.list_personal_tokens(user)
      assert listed.id == token.id

      assert {:ok, _} = ApiTokens.revoke_personal_token(user, token.id)
      assert ApiTokens.list_personal_tokens(user) == []
      assert ApiTokens.authenticate(raw) == :error
    end

    test "revoke only touches the user's own token", %{user: user} do
      other = confirmed_user_fixture()
      {:ok, {token, _}} = ApiTokens.create_personal_token(other, %{name: "theirs"})

      assert ApiTokens.revoke_personal_token(user, token.id) == :error
    end

    test "an expired personal token does not authenticate", %{user: user} do
      {:ok, {token, raw}} = ApiTokens.create_personal_token(user)
      past = DateTime.utc_now() |> DateTime.add(-1, :day) |> DateTime.truncate(:second)
      repo().update_all(from(t in ApiToken, where: t.id == ^token.id), set: [expires_at: past])

      assert ApiTokens.authenticate(raw) == :error
    end
  end
end
