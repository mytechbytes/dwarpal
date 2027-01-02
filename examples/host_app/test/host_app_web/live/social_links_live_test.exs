defmodule HostAppWeb.SocialLinksLiveTest do
  use HostAppWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers

  alias Dwarpal.{Settings, SocialLinks}

  setup do
    Dwarpal.RateLimit.ETS.reset()
    Settings.reset()
    on_exit(&Settings.reset/0)
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{name: "Acme", slug: "social-host"})
    %{owner: owner, workspace: workspace}
  end

  test "a workspace sets and clears its links", %{
    conn: conn,
    owner: owner,
    workspace: workspace
  } do
    {:ok, view, _} = conn |> log_in_user(owner) |> live("/w/social-host/settings")
    refute has_element?(view, "#social_footer")
    refute has_element?(view, "#override_social-x")

    view
    |> form("#social_links_form", %{"social" => %{"x" => " https://x.com/team "}})
    |> render_submit()

    assert SocialLinks.own(workspace) == %{"social.x" => "https://x.com/team"}
    {:ok, view, _} = conn |> log_in_user(owner) |> live("/w/social-host/settings")
    assert has_element?(view, ~s(#social_footer a[href="https://x.com/team"]))

    view |> form("#social_links_form", %{"social" => %{"x" => ""}}) |> render_submit()
    assert SocialLinks.own(workspace) == %{}

    html =
      view
      |> form("#social_links_form", %{"social" => %{"x" => "javascript:alert(1)"}})
      |> render_submit()

    assert html =~ "could not be saved"
    assert SocialLinks.own(workspace) == %{}
  end

  test "the site's links are set on General and reach signed-out pages", %{
    conn: conn,
    owner: owner
  } do
    {:ok, _} = Dwarpal.Platform.grant(owner, "platform_admin")
    {:ok, view, _} = conn |> log_in_user(owner) |> live("/admin/general")

    view
    |> form("#social_form", %{"social" => %{"github" => "https://github.com/acme"}})
    |> render_submit()

    assert Settings.get("social.github") == "https://github.com/acme"

    {:ok, view, _} = live(Phoenix.ConnTest.build_conn(), "/users/confirm")
    assert has_element?(view, ~s(#site_footer a[href="https://github.com/acme"]))

    {:ok, view, _} = live(Phoenix.ConnTest.build_conn(), "/users/log-in")
    assert has_element?(view, "#social_github")
  end
end
