defmodule HostAppWeb.UserLive.ApiTokensTest do
  use HostAppWeb.ConnCase, async: true

  import Ecto.Query

  alias Dwarpal.ApiTokens

  setup :register_and_log_in_user

  test "creates a token, shows it once, and lists it", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/users/settings/api-tokens")

    refute has_element?(lv, "#new_token")

    lv |> element("#create_token_button") |> render_click()

    lv
    |> form("#api_token_form", %{"name" => "laptop", "scopes" => "reports:read"})
    |> render_submit()

    # The one chance to copy it: the page shows the real value.
    assert render(element(lv, "#new_token_value")) =~ ~r/>\s*[A-Za-z0-9_\-.]{20,}\s*</
    refute render(element(lv, "#new_token_value")) =~ "@new_token"
    assert has_element?(lv, "#token_list", "laptop")
    # The drawer closes once the token is made.
    refute has_element?(lv, "#api_token_form")
  end

  test "revokes a token", %{conn: conn, user: user} do
    {:ok, {token, _raw}} = ApiTokens.create_personal_token(user, %{name: "old"})
    {:ok, lv, _html} = live(conn, ~p"/users/settings/api-tokens")

    assert has_element?(lv, "#token-#{token.id}")

    lv |> element("#token_actions_#{token.id} button", "Revoke") |> render_click()

    refute has_element?(lv, "#token-#{token.id}")
    assert ApiTokens.list_personal_tokens(user) == []
  end

  test "searches by name or scope and filters by status", %{conn: conn, user: user} do
    {:ok, _} = ApiTokens.create_personal_token(user, %{name: "laptop", scopes: ["reports:read"]})
    {:ok, {old, _}} = ApiTokens.create_personal_token(user, %{name: "ci-job"})

    HostApp.Repo.update_all(
      from(t in Dwarpal.Accounts.ApiToken, where: t.id == ^old.id),
      set: [
        expires_at: DateTime.add(DateTime.utc_now(), -3600, :second) |> DateTime.truncate(:second)
      ]
    )

    {:ok, lv, _} = live(conn, ~p"/users/settings/api-tokens?q=reports")
    assert has_element?(lv, "#tokens", "laptop")
    refute has_element?(lv, "#tokens", "ci-job")

    {:ok, lv, _} = live(conn, ~p"/users/settings/api-tokens?status[]=expired")
    assert has_element?(lv, "#tokens", "ci-job")
    assert has_element?(lv, "#tokens", "Expired")
    refute has_element?(lv, "#tokens", "laptop")
    assert has_element?(lv, "#applied_filters", "Expired")
  end

  test "the settings page links to the token screen", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/users/settings/api-tokens")
    assert has_element?(lv, "a[href='/users/settings/security']")
    assert has_element?(lv, "a[aria-current='page']", "API tokens")
  end
end
