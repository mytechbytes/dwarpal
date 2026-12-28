defmodule Dwarpal.AuthTest do
  use Dwarpal.DataCase, async: true

  import Dwarpal.TestHelpers
  import Plug.Conn
  import Phoenix.ConnTest, only: [redirected_to: 1, redirected_to: 2]

  alias Dwarpal.{Accounts, Auth, Scope}
  alias Dwarpal.Accounts.UserToken

  @secret String.duplicate("s", 64)

  defp new_conn(path \\ "/", method \\ :get) do
    method
    |> Plug.Test.conn(path)
    |> Map.put(:secret_key_base, @secret)
    |> Plug.Test.init_test_session(%{})
    |> Phoenix.Controller.fetch_flash([])
  end

  defp token_rows(user), do: TestRepo.all(from t in UserToken, where: t.user_id == ^user.id)

  describe "log_in_user/3" do
    test "creates a session, rotates it and redirects to signed_in_path" do
      user = user_fixture()
      conn = Auth.log_in_user(new_conn(), user)

      token = get_session(conn, :user_token)
      assert Accounts.get_user_by_session_token(token).id == user.id
      assert get_session(conn, :live_socket_id) == Auth.live_socket_id(token)
      assert conn.private.plug_session_info == :renew
      assert redirected_to(conn) == "/"
      refute conn.resp_cookies["_dwarpal_remember_me"]
    end

    test "sends the user back to the page they came from" do
      user = user_fixture()
      conn = new_conn() |> put_session(:user_return_to, "/w/acme/invoices?page=2")
      conn = Auth.log_in_user(conn, user)

      assert redirected_to(conn) == "/w/acme/invoices?page=2"
      refute get_session(conn, :user_return_to)
    end

    test "never redirects to another host" do
      user = user_fixture()

      for unsafe <- ["//evil.example", "https://evil.example", "/\\evil.example", "evil", "", nil] do
        conn = new_conn() |> put_session(:user_return_to, unsafe)

        assert redirected_to(Auth.log_in_user(conn, user)) == "/",
               "should reject #{inspect(unsafe)}"
      end
    end

    test "a stale user_token in the session is replaced and ended" do
      first = user_fixture()
      second = user_fixture()
      old_token = Accounts.generate_user_session_token(first)

      conn = new_conn() |> put_session(:user_token, old_token) |> Auth.log_in_user(second)

      refute Accounts.get_user_by_session_token(old_token)
      assert Accounts.get_user_by_session_token(get_session(conn, :user_token)).id == second.id
    end

    test "remember me writes a signed, http-only cookie and a long-lived token" do
      user = user_fixture()
      conn = Auth.log_in_user(new_conn(), user, %{"remember_me" => "true"})

      cookie = conn.resp_cookies["_dwarpal_remember_me"]
      assert cookie.max_age == 60 * 24 * 60 * 60
      assert cookie.http_only
      assert cookie.secure
      assert cookie.same_site == "Lax"
      assert Accounts.remember_me_session?(get_session(conn, :user_token))
    end

    test "remember me also accepts the checkbox value `on`" do
      conn = Auth.log_in_user(new_conn(), user_fixture(), %{"remember_me" => "on"})
      assert conn.resp_cookies["_dwarpal_remember_me"]
    end

    test "any other remember_me value is ignored" do
      conn = Auth.log_in_user(new_conn(), user_fixture(), %{"remember_me" => "false"})
      refute conn.resp_cookies["_dwarpal_remember_me"]
    end
  end

  describe "create_session/3" do
    test "keeps an account that was waiting to be deleted, and says so" do
      {:ok, user, _tokens} = Accounts.request_account_deletion(user_fixture())

      conn = Auth.log_in_user(new_conn(), user)

      refute Accounts.deletion_scheduled?(Accounts.get_user!(user.id))
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "deletion was cancelled"
    end

    test "signs in without redirecting" do
      user = user_fixture()
      conn = Auth.create_session(new_conn(), user)

      assert conn.status == nil
      assert Accounts.get_user_by_session_token(get_session(conn, :user_token))
    end
  end

  describe "log_out_user/2" do
    test "ends this device's session, clears the cookie and redirects" do
      user = user_fixture()
      other = Accounts.generate_user_session_token(user)
      token = Accounts.generate_user_session_token(user)

      conn =
        new_conn()
        |> put_session(:user_token, token)
        |> Auth.log_out_user()

      refute Accounts.get_user_by_session_token(token)
      assert Accounts.get_user_by_session_token(other)
      assert conn.private.plug_session_info == :renew
      assert conn.resp_cookies["_dwarpal_remember_me"].max_age == 0
      assert redirected_to(conn) == "/"

      topic = Auth.live_socket_id(token)
      assert_received {:broadcast, ^topic, "disconnect", %{}}
    end

    test "all_devices: ends every session and disconnects each of them" do
      user = user_fixture()
      one = Accounts.generate_user_session_token(user)
      two = Accounts.generate_user_session_token(user)
      bystander = Accounts.generate_user_session_token(user_fixture())

      conn =
        new_conn()
        |> put_session(:user_token, one)
        |> assign(:current_scope, Scope.for_user(user))
        |> Auth.log_out_user(all_devices: true)

      assert redirected_to(conn) == "/"
      refute Accounts.get_user_by_session_token(one)
      refute Accounts.get_user_by_session_token(two)
      assert Accounts.get_user_by_session_token(bystander)
      assert token_rows(user) == []

      for raw <- [one, two] do
        topic = Auth.live_socket_id(raw)
        assert_received {:broadcast, ^topic, "disconnect", %{}}
      end
    end

    test "works when nobody is signed in" do
      conn = Auth.log_out_user(new_conn())
      assert redirected_to(conn) == "/"
      refute_received {:broadcast, _, _, _}
    end

    test "all_devices without a signed-in user only redirects" do
      conn =
        new_conn() |> assign(:current_scope, Scope.new()) |> Auth.log_out_user(all_devices: true)

      assert redirected_to(conn) == "/"
    end
  end

  describe "fetch_current_scope_for_user/2" do
    test "assigns the signed-in user from the session" do
      user = user_fixture()
      conn = new_conn() |> log_in_user(user) |> Auth.fetch_current_scope_for_user([])

      assert %Scope{user: found} = conn.assigns.current_scope
      assert found.id == user.id
    end

    test "assigns an anonymous scope when nobody is signed in" do
      conn = Auth.fetch_current_scope_for_user(new_conn(), [])
      refute Scope.signed_in?(conn.assigns.current_scope)
    end

    test "an unknown token gives an anonymous scope" do
      conn =
        new_conn()
        |> put_session(:user_token, :crypto.strong_rand_bytes(32))
        |> Auth.fetch_current_scope_for_user([])

      refute Scope.signed_in?(conn.assigns.current_scope)
    end

    test "signs in from the remember me cookie and restores the session" do
      user = user_fixture()
      signed = Auth.log_in_user(new_conn(), user, %{"remember_me" => "true"})
      cookie_value = signed.resp_cookies["_dwarpal_remember_me"].value

      conn =
        new_conn()
        |> Plug.Test.put_req_cookie("_dwarpal_remember_me", cookie_value)
        |> Auth.fetch_current_scope_for_user([])

      assert conn.assigns.current_scope.user.id == user.id
      assert get_session(conn, :user_token) == get_session(signed, :user_token)
      assert get_session(conn, :live_socket_id)
    end

    test "a tampered remember me cookie is ignored" do
      conn =
        new_conn()
        |> Plug.Test.put_req_cookie("_dwarpal_remember_me", "tampered")
        |> Auth.fetch_current_scope_for_user([])

      refute Scope.signed_in?(conn.assigns.current_scope)
    end
  end

  describe "require_authenticated_user/2" do
    test "lets signed-in users through" do
      user = user_fixture()

      conn =
        new_conn()
        |> assign(:current_scope, Scope.for_user(user))
        |> Auth.require_authenticated_user([])

      refute conn.halted
    end

    test "sends visitors to sign in and remembers the page for GET" do
      conn = "/w/acme/invoices?page=2" |> new_conn() |> Auth.require_authenticated_user([])

      assert conn.halted
      assert redirected_to(conn, 302) == "/users/log-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "must log in"
      assert get_session(conn, :user_return_to) == "/w/acme/invoices?page=2"
    end

    test "does not remember the page for other methods" do
      conn = "/w/acme/invoices" |> new_conn(:post) |> Auth.require_authenticated_user([])

      assert conn.halted
      refute get_session(conn, :user_return_to)
    end
  end

  describe "redirect_if_user_is_authenticated/2" do
    test "redirects signed-in users" do
      conn =
        new_conn()
        |> assign(:current_scope, Scope.for_user(user_fixture()))
        |> Auth.redirect_if_user_is_authenticated([])

      assert conn.halted
      assert redirected_to(conn) == "/"
    end

    test "lets visitors through, with or without a scope" do
      refute Auth.redirect_if_user_is_authenticated(new_conn(), []).halted

      conn =
        new_conn()
        |> assign(:current_scope, Scope.new())
        |> Auth.redirect_if_user_is_authenticated([])

      refute conn.halted
    end
  end

  describe "disconnect_sessions/1" do
    test "broadcasts a disconnect for each session token and ignores other tokens" do
      user = user_fixture()
      raw = Accounts.generate_user_session_token(user)
      {:ok, {_user, tokens}} = login_with_magic_link(user)
      assert Enum.any?(tokens, &(&1.context == "session"))

      assert :ok = Auth.disconnect_sessions(tokens)
      topic = Auth.live_socket_id(raw)
      assert_received {:broadcast, ^topic, "disconnect", %{}}
      refute_received {:broadcast, _, _, _}
    end

    test "does nothing for an empty list" do
      assert :ok = Auth.disconnect_sessions([])
      refute_received {:broadcast, _, _, _}
    end
  end

  # An unverified user's magic link sign-in revokes every earlier token.
  defp login_with_magic_link(user) do
    token = extract_user_token(&Accounts.deliver_login_instructions(user, &1))
    Accounts.login_user_by_magic_link(token)
  end

  describe "safe_path/1" do
    test "allows local paths only" do
      assert Auth.safe_path("/a/b?c=1") == "/a/b?c=1"
      assert Auth.safe_path("/") == "/"
      refute Auth.safe_path("//evil.example")
      refute Auth.safe_path("/\\evil.example")
      refute Auth.safe_path("http://evil.example")
      refute Auth.safe_path(nil)
      refute Auth.safe_path(123)
    end
  end
end
