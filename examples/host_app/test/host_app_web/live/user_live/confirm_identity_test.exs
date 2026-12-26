defmodule HostAppWeb.UserLive.ConfirmIdentityTest do
  use HostAppWeb.ConnCase, async: false

  alias Dwarpal.TestHelpers

  setup %{conn: conn} do
    user = TestHelpers.confirmed_user_fixture()
    %{conn: log_in_user(conn, user), user: user}
  end

  defp age do
    HostApp.Repo.query!(
      "UPDATE dwarpal_user_tokens SET authenticated_at = now() - interval '1 hour'"
    )
  end

  test "a fresh session is not asked again", %{conn: conn} do
    {:ok, lv, _} = live(conn, ~p"/users/settings/two-factor")
    assert has_element?(lv, "h1", "Two-factor")
  end

  test "an old session confirms, then does the thing it came for", %{conn: conn} do
    age()
    {:ok, lv, _} = live(conn, ~p"/users/settings/api-tokens")

    assert {:error, {:redirect, %{to: to}}} = render_submit(lv, "create", %{})
    assert to =~ "/users/confirm-identity?return_to=%2Fusers%2Fsettings%2Fapi-tokens"

    {:ok, confirm, _} = live(conn, to)

    confirm
    |> form("#reauth_password_form", reauth: %{password: "wrong password here"})
    |> render_submit()

    assert render(confirm) =~ "That did not match"

    assert {:error, {:redirect, %{to: "/users/settings/api-tokens"}}} =
             confirm
             |> form("#reauth_password_form",
               reauth: %{password: TestHelpers.valid_user_password()}
             )
             |> render_submit()
  end

  test "deleting the account asks too", %{conn: conn} do
    age()
    conn = post(conn, ~p"/users/settings/delete")

    assert redirected_to(conn) == "/users/confirm-identity"
  end

  test "an emailed link confirms", %{conn: conn, user: user} do
    age()
    me = self()

    Dwarpal.Reauth.deliver_link(user, fn token ->
      send(me, {:token, token})
      token
    end)

    assert_receive {:token, token}

    {:ok, lv, _} = live(conn, ~p"/users/confirm-identity/#{token}")

    assert {:error, {:redirect, _}} = lv |> element("#use_reauth_link") |> render_click()
  end
end
