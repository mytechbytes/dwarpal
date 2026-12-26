defmodule Dwarpal.ApiTokensTest do
  use Dwarpal.DataCase, async: false

  import Ecto.Query, only: [from: 2]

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

  describe "JWT access tokens (TK-03)" do
    setup %{user: user} do
      {private, public} = keypair()

      put_config(
        tokens: [
          access_format: :jwt,
          jwt: [issuer: "dwarpal", audience: "dwarpal", signing_key: private]
        ]
      )

      %{user: user, private: private, public: public}
    end

    test "issue_pair mints an RS256 JWT that verifies and authenticates", %{user: user} do
      pair = ApiTokens.issue_pair(user)

      # Three dot-separated segments — a JWT, not the internal token.
      assert match?([_, _, _], String.split(pair.access, "."))
      assert {:ok, %{user_id: id, scopes: ["*"]}} = ApiTokens.verify_access(pair.access)
      assert id == user.id
      assert {:ok, %{id: ^id}, :all} = ApiTokens.authenticate(pair.access)
    end

    test "jwks publishes only the public half of the signing key" do
      %{"keys" => [key]} = ApiTokens.jwks()

      assert key["kty"] == "RSA"
      assert key["use"] == "sig"
      assert key["alg"] == "RS256"
      assert key["kid"]
      # No private components are exposed.
      refute key["d"]
    end

    test "a third party verifies a token with the JWKS public key alone", %{user: user} do
      pair = ApiTokens.issue_pair(user)
      %{"keys" => [jwk_map]} = ApiTokens.jwks()

      jwk = JOSE.JWK.from_map(jwk_map)
      assert {true, _claims, _} = JOSE.JWT.verify_strict(jwk, ["RS256"], pair.access)
    end

    test "verification still accepts an internal token minted before the switch", %{user: user} do
      # Mint an internal token, then switch to :jwt.
      put_config(tokens: [access_format: :internal])
      internal = ApiTokens.issue_pair(user).access
      put_config(tokens: [access_format: :jwt])

      assert {:ok, %{user_id: _}} = ApiTokens.verify_access(internal)
      assert {:ok, %{user_id: _}} = ApiTokens.verify_access(ApiTokens.issue_pair(user).access)
    end

    test "rejects a JWT whose audience does not match", %{user: user} do
      pair = ApiTokens.issue_pair(user)
      put_config(tokens: [jwt: [audience: "someone-else"]])

      assert ApiTokens.verify_access(pair.access) == :error
    end

    test "rejects an expired JWT", %{user: user, private: private} do
      past = System.system_time(:second) - 60

      token =
        sign_jwt(private, %{
          "sub" => user.id,
          "aud" => "dwarpal",
          "iss" => "dwarpal",
          "exp" => past
        })

      assert ApiTokens.verify_access(token) == :error
    end

    test "rejects a JWT signed by an unknown key", %{user: user} do
      {other_private, _} = keypair()
      future = System.system_time(:second) + 600

      token =
        sign_jwt(other_private, %{
          "sub" => user.id,
          "aud" => "dwarpal",
          "iss" => "dwarpal",
          "exp" => future
        })

      assert ApiTokens.verify_access(token) == :error
    end

    test "a rotated-out key still verifies via extra_public_keys", %{
      user: user,
      public: old_public
    } do
      # A token minted under the old key.
      old = ApiTokens.issue_pair(user).access

      # Rotate: a new signing key, keeping the old public key for the overlap.
      {new_private, _} = keypair()

      put_config(tokens: [jwt: [signing_key: new_private, extra_public_keys: [old_public]]])

      # The old token still verifies, and the JWKS now carries both keys.
      assert {:ok, %{user_id: _}} = ApiTokens.verify_access(old)
      assert {:ok, %{user_id: _}} = ApiTokens.verify_access(ApiTokens.issue_pair(user).access)
      assert %{"keys" => [_, _]} = ApiTokens.jwks()
    end
  end

  defp keypair do
    jwk = JOSE.JWK.generate_key({:rsa, 2048})
    {_, private} = JOSE.JWK.to_pem(jwk)
    {_, public} = JOSE.JWK.to_pem(JOSE.JWK.to_public(jwk))
    {private, public}
  end

  defp sign_jwt(private_pem, claims) do
    jwk = JOSE.JWK.from_pem(private_pem)
    header = %{"alg" => "RS256", "typ" => "JWT", "kid" => JOSE.JWK.thumbprint(jwk)}
    {_, token} = JOSE.JWS.compact(JOSE.JWT.sign(jwk, header, claims))
    token
  end

  describe "blocked accounts (TK-04, TK-05, TK-08)" do
    setup %{user: user} do
      {:ok, {_token, personal}} = ApiTokens.create_personal_token(user)
      %{pair: ApiTokens.issue_pair(user), personal: personal}
    end

    defp change(user, changes),
      do: user |> Ecto.Changeset.change(changes) |> repo().update!()

    test "a suspended user's tokens are all refused", %{user: user} = ctx do
      change(user, suspended_at: DateTime.utc_now(:second))

      assert ApiTokens.authenticate(ctx.personal) == :error
      assert ApiTokens.authenticate(ctx.pair.access) == :error
      assert ApiTokens.refresh(ctx.pair.refresh) == :error
      # nothing was rotated or issued
      assert repo().aggregate(ApiToken, :count) == 2
    end

    test "tokens are refused while deletion is pending, and work again after",
         %{user: user} = ctx do
      {:ok, pending, _} = Dwarpal.Accounts.request_account_deletion(user)

      assert ApiTokens.authenticate(ctx.personal) == :error
      assert ApiTokens.authenticate(ctx.pair.access) == :error
      assert ApiTokens.refresh(ctx.pair.refresh) == :error

      {:ok, _} = Dwarpal.Accounts.cancel_account_deletion(pending)
      assert {:ok, _, _} = ApiTokens.authenticate(ctx.personal)
    end

    test "a password change ends refresh tokens and keeps personal ones", %{user: user} = ctx do
      {:ok, _} =
        Dwarpal.Accounts.update_user_password(user, valid_user_password(), %{
          password: "a brand new password"
        })

      assert ApiTokens.refresh(ctx.pair.refresh) == :error
      assert {:ok, _, _} = ApiTokens.authenticate(ctx.personal)
    end

    test "a password reset ends refresh and personal tokens", %{user: user} = ctx do
      {:ok, _} =
        Dwarpal.Accounts.reset_user_password(user, %{password: "a brand new password"})

      assert ApiTokens.refresh(ctx.pair.refresh) == :error
      assert ApiTokens.authenticate(ctx.personal) == :error

      assert [_] =
               repo().all(from e in Dwarpal.Audit.Event, where: e.action == "api_token.revoked")
    end

    test "a failed password reset revokes nothing", %{user: user} = ctx do
      {:error, _} = Dwarpal.Accounts.reset_user_password(user, %{password: "short"})

      assert {:ok, _, _} = ApiTokens.authenticate(ctx.personal)
      assert {:ok, _} = ApiTokens.refresh(ctx.pair.refresh)
    end
  end

  describe "refresh token reuse" do
    setup do
      user = Dwarpal.TestHelpers.confirmed_user_fixture()
      %{user: user, first: ApiTokens.issue_pair(user)}
    end

    defp later do
      Dwarpal.TestRepo.query!(
        "UPDATE dwarpal_api_tokens SET used_at = used_at - interval '11 seconds'"
      )
    end

    test "a used token revokes its whole family, and only its own", ctx do
      {:ok, second} = ApiTokens.refresh(ctx.first.refresh)
      other = ApiTokens.issue_pair(ctx.user)
      later()

      assert ApiTokens.refresh(ctx.first.refresh) == :error
      assert ApiTokens.refresh(second.refresh) == :error
      assert {:ok, _} = ApiTokens.refresh(other.refresh)

      assert Dwarpal.TestRepo.aggregate(
               from(e in Dwarpal.Audit.Event, where: e.action == "api_token.reuse_detected"),
               :count
             ) == 1

      assert [%{kind: "api_token_reuse"}] = Dwarpal.Notifications.list(ctx.user)
    end

    test "a quick repeat is refused and keeps the family", ctx do
      {:ok, second} = ApiTokens.refresh(ctx.first.refresh)

      assert ApiTokens.refresh(ctx.first.refresh) == :error
      assert {:ok, _} = ApiTokens.refresh(second.refresh)
    end

    test "a token from before the upgrade is its own family", ctx do
      Dwarpal.TestRepo.query!("UPDATE dwarpal_api_tokens SET family_id = NULL")

      {:ok, second} = ApiTokens.refresh(ctx.first.refresh)
      later()

      assert ApiTokens.refresh(ctx.first.refresh) == :error
      assert ApiTokens.refresh(second.refresh) == :error
    end
  end
end
