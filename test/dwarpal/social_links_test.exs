defmodule Dwarpal.SocialLinksTest do
  # Not async: the settings cache and the config are global.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.Accounts.UserNotifier
  alias Dwarpal.{Settings, SocialLinks}

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "social-co"})
    %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
  end

  defp urls(links), do: Enum.map(links, &{&1.network, &1.url})

  test "nothing is shown until a link is added", %{workspace: workspace} do
    assert SocialLinks.get() == []
    assert SocialLinks.get(workspace) == []
  end

  test "the site's links come from the config, then the setting" do
    put_config(social: [github: "https://github.com/acme"])
    assert urls(SocialLinks.get()) == [github: "https://github.com/acme"]

    {:ok, _} = Settings.put("social.x", "https://x.com/acme")

    assert urls(SocialLinks.get()) == [
             x: "https://x.com/acme",
             github: "https://github.com/acme"
           ]
  end

  test "a workspace with links of its own shows only those", %{
    scope: scope,
    workspace: workspace
  } do
    {:ok, _} = Settings.put("social.x", "https://x.com/site")
    assert urls(SocialLinks.get(workspace)) == [x: "https://x.com/site"]

    {:ok, _} = Settings.put(scope, "social.youtube", "https://youtube.com/@team")
    assert urls(SocialLinks.get(workspace)) == [youtube: "https://youtube.com/@team"]
    assert urls(SocialLinks.get()) == [x: "https://x.com/site"]

    {:ok, _} = Settings.delete(scope, "social.youtube")
    assert urls(SocialLinks.get(workspace)) == [x: "https://x.com/site"]
  end

  test "only web addresses are accepted", %{scope: scope} do
    for bad <- ["javascript:alert(1)", "x.com/acme", ""] do
      assert {:error, {:invalid_value, _, _}} = Settings.put("social.x", bad)
      assert {:error, {:invalid_value, _, _}} = Settings.put(scope, "social.x", bad)
    end
  end

  test "emails carry the links, and an invitation its workspace's", %{
    owner: owner,
    scope: scope,
    workspace: workspace
  } do
    {:ok, email} = UserNotifier.deliver_magic_link_instructions(owner, "https://x.test/m")
    refute email.html_body =~ "Instagram"

    {:ok, _} = Settings.put("social.instagram", "https://instagram.com/site")
    {:ok, _} = Settings.put(scope, "social.linkedin", "https://linkedin.com/company/team")

    {:ok, email} = UserNotifier.deliver_magic_link_instructions(owner, "https://x.test/m")
    assert email.html_body =~ ~s(href="https://instagram.com/site")

    {:ok, email} =
      UserNotifier.deliver_invitation(
        "new@x.test",
        workspace,
        owner,
        "https://x.test/i",
        DateTime.utc_now()
      )

    assert email.html_body =~ ~s(href="https://linkedin.com/company/team")
    refute email.html_body =~ "instagram.com"
  end
end
