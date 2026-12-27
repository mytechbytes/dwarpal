defmodule Dwarpal.AuthApiTest do
  use Dwarpal.DataCase, async: false

  import Plug.Test
  import Plug.Conn
  import Dwarpal.TestHelpers
  import Dwarpal.ConfigHelpers

  alias Dwarpal.{ApiTokens, Auth, Scope, ServiceToken, ServiceTokens}

  @key "2qbKhVXjxYdZCvNfJHa3A2b/u7AqomTXX8lRD/PsxIk="

  setup do
    put_config(token_signing_secret: @key)
    %{user: confirmed_user_fixture()}
  end

  defp bearer(raw), do: conn(:get, "/") |> put_req_header("authorization", "Bearer " <> raw)

  describe "fetch_api_token/2" do
    test "sets the user and scopes from a personal token", %{user: user} do
      {:ok, {_t, raw}} = ApiTokens.create_personal_token(user, %{scopes: ["reports:read"]})

      conn = Auth.fetch_api_token(bearer(raw), [])

      assert conn.assigns.current_scope.user.id == user.id
      assert MapSet.member?(conn.assigns.api_scopes, "reports:read")
    end

    test "sets :all scopes from a signed access token", %{user: user} do
      %{access: access} = ApiTokens.issue_pair(user)
      conn = Auth.fetch_api_token(bearer(access), [])
      assert conn.assigns.api_scopes == :all
    end

    test "sets the service principal and scopes from a service token (TK-02)" do
      {:ok, {token, raw}} = ServiceTokens.create_token("worker", %{scopes: ["reports:read"]})

      conn = Auth.fetch_api_token(bearer(raw), [])

      assert %ServiceToken{id: id} = conn.assigns.current_scope.service
      assert id == token.id
      refute Scope.signed_in?(conn.assigns.current_scope)
      assert Scope.authenticated?(conn.assigns.current_scope)
      assert MapSet.member?(conn.assigns.api_scopes, "reports:read")
    end

    test "leaves an anonymous scope when there is no token" do
      conn = Auth.fetch_api_token(conn(:get, "/"), [])
      refute Scope.authenticated?(conn.assigns.current_scope)
    end
  end

  describe "scoped tokens" do
    defp call(raw, opts \\ [], private \\ nil) do
      conn = bearer(raw)
      conn = if private, do: put_private(conn, :dwarpal_scope, private), else: conn

      conn |> Auth.fetch_api_token([]) |> Auth.require_authenticated_api(opts)
    end

    setup %{user: user} do
      {:ok, {_, limited}} = ApiTokens.create_personal_token(user, %{scopes: ["reports:read"]})
      {:ok, {_, plain}} = ApiTokens.create_personal_token(user, %{})
      %{limited: limited, plain: plain}
    end

    test "are refused where no scope is named", %{limited: limited, plain: plain} do
      assert call(limited).status == 403
      refute call(plain).halted
      refute call(ApiTokens.issue_pair(confirmed_user_fixture()).access).halted
    end

    test "pass where their scope, or any token, is named", %{limited: limited} do
      refute call(limited, scope: "reports:read").halted
      refute call(limited, any_token: true).halted
      refute call(limited, [], "reports:read").halted
      refute call(limited, [], :any).halted
    end

    test "need the scope that is named", %{limited: limited, plain: plain} do
      assert call(limited, scope: "reports:write").status == 403
      assert call(plain, [], "reports:read").status == 403
    end

    test "are let through unnamed routes when strictness is off", %{limited: limited} do
      put_config(token_signing_secret: @key, api_tokens: [strict_scopes: false])

      refute call(limited).halted
    end
  end

  describe "require_authenticated_api/2" do
    test "halts with 401 when anonymous" do
      conn =
        conn(:get, "/")
        |> assign(:current_scope, Scope.new())
        |> Auth.require_authenticated_api([])

      assert conn.halted
      assert conn.status == 401
    end

    test "passes a signed-in scope through", %{user: user} do
      conn =
        conn(:get, "/")
        |> assign(:current_scope, Scope.for_user(user))
        |> Auth.require_authenticated_api([])

      refute conn.halted
    end

    test "passes a service scope through (TK-02)" do
      conn =
        conn(:get, "/")
        |> assign(:current_scope, Scope.for_service(%ServiceToken{name: "worker"}))
        |> Auth.require_authenticated_api([])

      refute conn.halted
    end
  end

  describe "require_scope/2" do
    test "passes when the scope is present" do
      conn =
        conn(:get, "/")
        |> assign(:api_scopes, MapSet.new(["reports:read"]))
        |> Auth.require_scope("reports:read")

      refute conn.halted
    end

    test "a full-access (:all) token passes any scope" do
      conn = conn(:get, "/") |> assign(:api_scopes, :all) |> Auth.require_scope("anything")
      refute conn.halted
    end

    test "halts with 403 when the scope is missing" do
      conn =
        conn(:get, "/")
        |> assign(:api_scopes, MapSet.new(["other"]))
        |> Auth.require_scope("reports:read")

      assert conn.halted
      assert conn.status == 403
    end
  end
end
