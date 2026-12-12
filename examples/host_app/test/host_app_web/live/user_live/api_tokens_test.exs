defmodule HostAppWeb.UserLive.ApiTokensTest do
  use HostAppWeb.ConnCase, async: true

  alias Dwarpal.ApiTokens

  setup :register_and_log_in_user

  test "creates a token, shows it once, and lists it", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/users/settings/api-tokens")

    refute has_element?(lv, "#new_token")

    lv
    |> form("#api_token_form", %{"name" => "laptop", "scopes" => "reports:read"})
    |> render_submit()

    assert has_element?(lv, "#new_token_value")
    assert has_element?(lv, "#token_list", "laptop")
  end

  test "revokes a token", %{conn: conn, user: user} do
    {:ok, {token, _raw}} = ApiTokens.create_personal_token(user, %{name: "old"})
    {:ok, lv, _html} = live(conn, ~p"/users/settings/api-tokens")

    assert has_element?(lv, "#token-#{token.id}")

    lv |> element("#token-#{token.id} a", "Revoke") |> render_click()

    refute has_element?(lv, "#token-#{token.id}")
    assert ApiTokens.list_personal_tokens(user) == []
  end

  test "the settings page links to the token screen", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/users/settings")
    assert has_element?(lv, "#api_tokens_link")
  end
end
