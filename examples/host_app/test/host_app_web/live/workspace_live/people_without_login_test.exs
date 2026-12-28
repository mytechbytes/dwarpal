defmodule HostAppWeb.WorkspaceLive.PeopleWithoutLoginTest do
  use HostAppWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers

  test "an owner adds a person and later turns on their sign-in", %{conn: conn} do
    owner = confirmed_user_fixture()
    workspace_fixture(owner, %{slug: "floor"})
    owner_conn = log_in_user(conn, owner)

    {:ok, lv, _} = live(owner_conn, ~p"/w/floor/members")
    lv |> element("#add_person") |> render_click()

    lv
    |> form("#add_person_form", person: %{name: "Ramu", roles: ["member"]})
    |> render_submit()

    ramu = Enum.find(HostApp.Repo.all(Dwarpal.Accounts.User), &(&1.name == "Ramu"))
    assert has_element?(lv, "#no_sign_in_#{ramu.id}")

    lv |> element("#turn_on_sign_in_#{ramu.id}") |> render_click()
    lv |> form("#sign_in_form", email: "ramu@floor.test") |> render_submit()
    token = sent_token()

    {:ok, confirm, _} = live(conn, ~p"/users/enable-sign-in/#{token}")
    assert has_element?(confirm, "#enable_sign_in_form")

    conn = post(conn, ~p"/users/enable-sign-in", %{"token" => token})
    assert redirected_to(conn) == ~p"/users/settings/security"
    assert get_session(conn, :user_token)

    assert {:error, {:live_redirect, %{to: "/users/log-in"}}} =
             live(build_conn(), ~p"/users/enable-sign-in/#{token}")
  end

  test "switching access off shuts the member out", %{conn: conn} do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "shut"})
    member = confirmed_user_fixture()
    membership_fixture(workspace, member, ["member"])
    member_conn = log_in_user(conn, member)

    {:ok, theirs, _} = live(member_conn, ~p"/w/shut/members")
    {:ok, lv, _} = live(log_in_user(conn, owner), ~p"/w/shut/members")
    lv |> element("#disable_access_#{member.id}") |> render_click()

    assert has_element?(lv, "#access_off_#{member.id}")
    assert_redirect(theirs)
    assert_error_sent 404, fn -> get(member_conn, ~p"/w/shut") end

    lv |> element("#enable_access_#{member.id}") |> render_click()
    refute has_element?(lv, "#access_off_#{member.id}")
  end

  defp sent_token do
    receive do
      {:email, %{text_body: body}} ->
        case Regex.run(~r{/users/enable-sign-in/(\S+)}, body) do
          [_, token] -> token
          nil -> sent_token()
        end
    after
      0 -> flunk("no sign-in link was sent")
    end
  end
end
