defmodule HostAppWeb.PageControllerTest do
  use HostAppWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert html_response(conn, 200) =~ "Welcome to HostApp"
  end

  # The sample app sends signed-in people to their workspace, but apps that keep
  # the generated page see it signed in, so it must not ask them to log in.
  test "the home page does not ask a signed-in person to log in" do
    user = Dwarpal.TestHelpers.confirmed_user_fixture()
    scope = Dwarpal.Scope.for_user(user)

    html =
      Phoenix.LiveViewTest.rendered_to_string(
        HostAppWeb.PageHTML.home(%{flash: %{}, current_scope: scope})
      )

    assert html =~ "You are signed in."
    refute html =~ "Log in, or create an account"
    assert html =~ ~s(id="signed_in")
  end
end
