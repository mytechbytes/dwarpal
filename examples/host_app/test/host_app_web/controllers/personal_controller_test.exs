defmodule HostAppWeb.PersonalControllerTest do
  use HostAppWeb.ConnCase

  import Dwarpal.TestHelpers

  alias Dwarpal.Workspaces

  describe "/me, a workspace with nothing in the URL" do
    setup :register_and_log_in_user

    test "is the signed-in user's own workspace, made when it is first needed", %{
      conn: conn,
      user: user
    } do
      assert Workspaces.list_workspaces(user) == []

      conn = get(conn, ~p"/me")
      assert text = text_response(conn, 200)
      assert text =~ user.email

      assert [{workspace, _membership}] = Workspaces.list_workspaces(user)
      assert workspace.personal_user_id == user.id
      assert text =~ workspace.slug

      # Asking again finds the same one.
      assert get(conn, ~p"/me") |> text_response(200) == text
      assert [_one] = Workspaces.list_workspaces(user)
    end

    test "each user gets their own", %{conn: conn, user: user} do
      other = confirmed_user_fixture()

      mine = conn |> get(~p"/me") |> text_response(200)
      theirs = build_conn() |> log_in_user(other) |> get(~p"/me") |> text_response(200)

      assert mine =~ user.email
      assert theirs =~ other.email
      refute mine =~ other.email
      refute theirs =~ user.email
    end

    test "the slug routes still work beside it", %{conn: conn, user: user} do
      workspace = workspace_fixture(user, %{name: "Acme", slug: "acme"})
      assert conn |> get(~p"/w/#{workspace.slug}") |> html_response(200) =~ "Acme"
    end
  end

  test "a visitor is sent to sign in", %{conn: conn} do
    assert redirected_to(get(conn, ~p"/me")) == ~p"/users/log-in"
  end

  test "a user whose email is not verified has no workspace there", %{conn: conn} do
    conn = log_in_user(conn, user_fixture())
    assert_error_sent(404, fn -> get(conn, ~p"/me") end)
  end
end
