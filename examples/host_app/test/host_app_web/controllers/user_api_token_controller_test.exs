defmodule HostAppWeb.UserApiTokenControllerTest do
  # async: false — one test toggles the api_tokens setting, whose cache is global.
  use HostAppWeb.ConnCase, async: false

  alias Dwarpal.TwoFactor

  setup do
    HostAppWeb.SettingsCache.settle()
    on_exit(&Dwarpal.Settings.reset/0)
    user = Dwarpal.TestHelpers.confirmed_user_fixture()
    %{user: user, password: Dwarpal.TestHelpers.valid_user_password()}
  end

  defp sign_in(conn, email, password),
    do: post(conn, ~p"/api/tokens", %{"email" => email, "password" => password})

  describe "POST /api/tokens" do
    test "returns an access/refresh pair for valid credentials", %{
      conn: conn,
      user: user,
      password: password
    } do
      conn = sign_in(conn, user.email, password)

      assert %{"access_token" => access, "refresh_token" => refresh, "token_type" => "bearer"} =
               json_response(conn, 201)

      assert is_binary(access)
      assert String.starts_with?(refresh, "dwp_")
    end

    test "rejects a wrong password", %{conn: conn, user: user} do
      conn = sign_in(conn, user.email, "wrong-password-123")
      assert json_response(conn, 401) == %{"error" => "invalid_credentials"}
    end

    test "refuses an account with two-factor on", %{conn: conn, user: user, password: password} do
      %{secret: secret} = TwoFactor.begin_enrollment(user)

      {:ok, _} =
        TwoFactor.confirm_enrollment(
          user,
          NimbleTOTP.verification_code(Base.decode32!(secret, padding: false))
        )

      conn = sign_in(conn, user.email, password)
      assert json_response(conn, 403) == %{"error" => "two_factor_required"}
    end

    test "is not found when the feature is off", %{conn: conn, user: user, password: password} do
      Dwarpal.Settings.put("api_tokens.enabled", false)
      conn = sign_in(conn, user.email, password)
      assert json_response(conn, 404) == %{"error" => "not_found"}
    end
  end

  describe "POST /api/tokens sign-in protections (AT-04)" do
    # An address of its own, so the shared rate-limit counters do not collide.
    defp own_ip(conn),
      do: %{conn | remote_ip: {10, 44, System.unique_integer([:positive]) |> rem(250), 1}}

    test "repeated wrong passwords lock the account and then answer 429", %{
      conn: conn,
      user: user,
      password: password
    } do
      conn = own_ip(conn)

      for _ <- 1..20 do
        attempt = sign_in(conn, user.email, "wrong-password-123")
        assert json_response(attempt, 401) == %{"error" => "invalid_credentials"}
      end

      assert Dwarpal.Accounts.locked?(Dwarpal.Accounts.get_user_by_email(user.email))

      limited = sign_in(conn, user.email, password)
      assert json_response(limited, 429) == %{"error" => "rate_limited"}
      assert [seconds] = get_resp_header(limited, "retry-after")
      assert String.to_integer(seconds) > 0
    end

    test "a suspended account gets the same 401", %{conn: conn, user: user, password: password} do
      user
      |> Ecto.Changeset.change(suspended_at: DateTime.utc_now(:second))
      |> HostApp.Repo.update!()

      conn = sign_in(own_ip(conn), user.email, password)
      assert json_response(conn, 401) == %{"error" => "invalid_credentials"}
    end

    test "a password is refused where the domain enforces SSO", %{conn: conn} do
      original = Dwarpal.Config.get()
      Dwarpal.Config.load!(Keyword.put(original, :sso, enabled: true))
      on_exit(fn -> Dwarpal.Config.load!(original) end)

      owner = Dwarpal.TestHelpers.confirmed_user_fixture()
      workspace = Dwarpal.TestHelpers.workspace_fixture(owner, %{slug: "sso-api"})

      Dwarpal.Tenant.system(fn ->
        HostApp.Repo.insert!(%Dwarpal.Workspaces.Domain{
          workspace_id: workspace.id,
          domain: "sso-api.test",
          verification_token: "tok",
          verified_at: DateTime.utc_now(:second)
        })
      end)

      {:ok, _} =
        Dwarpal.Sso.configure(Dwarpal.TestHelpers.workspace_scope(owner, workspace), %{
          discovery_url: "https://idp.example.com",
          client_id: "client",
          secret: "secret",
          enabled: true,
          enforced: true
        })

      user = Dwarpal.TestHelpers.confirmed_user_fixture(%{email: "alice@sso-api.test"})

      conn = sign_in(own_ip(conn), user.email, Dwarpal.TestHelpers.valid_user_password())
      assert json_response(conn, 401) == %{"error" => "invalid_credentials"}
    end

    test "a suspended user's tokens get 401", %{conn: conn, user: user, password: password} do
      %{"access_token" => access, "refresh_token" => refresh} =
        conn |> own_ip() |> sign_in(user.email, password) |> json_response(201)

      {:ok, {_token, personal}} = Dwarpal.ApiTokens.create_personal_token(user, %{name: "CI"})

      user
      |> Ecto.Changeset.change(suspended_at: DateTime.utc_now(:second))
      |> HostApp.Repo.update!()

      for bearer <- [access, personal] do
        conn =
          build_conn()
          |> put_req_header("authorization", "Bearer " <> bearer)
          |> get(~p"/api/me")

        assert json_response(conn, 401)
      end

      conn = post(build_conn(), ~p"/api/tokens/refresh", %{"refresh" => refresh})
      assert json_response(conn, 401) == %{"error" => "invalid_refresh_token"}
    end
  end

  describe "POST /api/tokens/refresh" do
    test "rotates a refresh token into a new pair", %{conn: conn, user: user, password: password} do
      %{"refresh_token" => refresh} = conn |> sign_in(user.email, password) |> json_response(201)

      conn = post(build_conn(), ~p"/api/tokens/refresh", %{"refresh" => refresh})
      assert %{"access_token" => _, "refresh_token" => new_refresh} = json_response(conn, 200)

      # the old refresh token no longer works
      conn = post(build_conn(), ~p"/api/tokens/refresh", %{"refresh" => refresh})
      assert json_response(conn, 401) == %{"error" => "invalid_refresh_token"}
      assert new_refresh != refresh
    end
  end

  describe "GET /api/me" do
    test "returns the bearer user", %{conn: conn, user: user, password: password} do
      %{"access_token" => access} = conn |> sign_in(user.email, password) |> json_response(201)

      conn =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> access)
        |> get(~p"/api/me")

      assert json_response(conn, 200)["email"] == user.email
    end

    test "rejects a request with no token", %{conn: conn} do
      conn = get(conn, ~p"/api/me")
      assert json_response(conn, 401) == %{"error" => "unauthorized"}
    end

    test "accepts a personal token as the bearer", %{user: user} do
      {:ok, {_token, raw}} = Dwarpal.ApiTokens.create_personal_token(user, %{name: "CI"})

      conn =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> raw)
        |> get(~p"/api/me")

      assert json_response(conn, 200)["id"] == user.id
    end

    test "accepts a service token as the bearer (TK-02)" do
      {:ok, {token, raw}} = Dwarpal.ServiceTokens.create_token("worker")

      conn =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> raw)
        |> get(~p"/api/me")

      assert json_response(conn, 200) == %{
               "type" => "service",
               "id" => token.id,
               "name" => "worker"
             }
    end
  end

  describe "GET /api/jwks (TK-03)" do
    test "returns an empty key set until a JWT signing key is configured", %{conn: conn} do
      assert conn |> get(~p"/api/jwks") |> json_response(200) == %{"keys" => []}
    end

    test "publishes the signing key's public half when JWT is configured", %{conn: conn} do
      jwk = JOSE.JWK.generate_key({:rsa, 2048})
      {_, private} = JOSE.JWK.to_pem(jwk)

      original = Dwarpal.Config.get()

      tokens =
        Keyword.merge(original[:tokens] || [],
          access_format: :jwt,
          jwt: [issuer: "dwarpal", audience: "dwarpal", signing_key: private]
        )

      Dwarpal.Config.load!(Keyword.put(original, :tokens, tokens))
      on_exit(fn -> Dwarpal.Config.load!(original) end)

      body = conn |> get(~p"/api/jwks") |> json_response(200)

      assert [%{"kty" => "RSA", "use" => "sig", "alg" => "RS256", "kid" => _} = key] =
               body["keys"]

      # The private exponent is never exposed.
      refute key["d"]
    end
  end
end
