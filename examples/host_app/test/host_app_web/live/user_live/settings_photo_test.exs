defmodule HostAppWeb.UserLive.SettingsPhotoTest do
  use HostAppWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers

  @jpeg <<0xFF, 0xD8, 0xFF, 0xE0, 0::size(400)>>

  defp data_url(bytes), do: "data:image/jpeg;base64," <> Base.encode64(bytes)

  setup %{conn: conn} do
    user = confirmed_user_fixture()
    %{conn: log_in_user(conn, user), user: user}
  end

  defp open_photo(conn) do
    {:ok, lv, _} = live(conn, ~p"/users/settings")
    lv |> element("#change_photo") |> render_click()
    lv
  end

  test "the photo button opens a cropper with an address field", %{conn: conn} do
    lv = open_photo(conn)

    assert has_element?(lv, "#photo_drawer #avatar_editor[phx-hook]")
    assert has_element?(lv, "#avatar_editor [data-canvas]")
    assert has_element?(lv, "#avatar_editor input[type=range]")
    assert has_element?(lv, "#avatar_url_form input[type=url]")
    refute has_element?(lv, "#remove_avatar")
  end

  test "a cropped picture is stored and shown as the avatar", %{conn: conn, user: user} do
    lv = open_photo(conn)

    render_hook(lv, "avatar_cropped", %{"data" => data_url(@jpeg)})

    user = Dwarpal.Accounts.get_user!(user.id)
    assert Dwarpal.Avatars.uploaded?(user.avatar_url)
    assert render(lv) =~ "Profile photo updated."
    assert has_element?(lv, ~s(#profile_card img[src="#{user.avatar_url}"]))
    refute has_element?(lv, "#photo_drawer")
  end

  test "something that is not a picture is refused", %{conn: conn, user: user} do
    lv = open_photo(conn)

    render_hook(lv, "avatar_cropped", %{"data" => data_url("<svg onload=alert(1)>")})
    assert render(lv) =~ "Use a PNG, JPEG or WebP picture."

    render_hook(lv, "avatar_cropped", %{"data" => "data:text/html;base64,AAAA"})
    assert render(lv) =~ "Use a PNG, JPEG or WebP picture."

    assert Dwarpal.Accounts.get_user!(user.id).avatar_url == nil
  end

  test "a web address can be used instead", %{conn: conn, user: user} do
    lv = open_photo(conn)

    lv
    |> form("#avatar_url_form", user: %{avatar_url: "https://img.test/me.png"})
    |> render_submit()

    assert Dwarpal.Accounts.get_user!(user.id).avatar_url == "https://img.test/me.png"
    assert has_element?(lv, ~s(#profile_card img[src="https://img.test/me.png"]))
  end

  test "a bad address shows an error and changes nothing", %{conn: conn, user: user} do
    lv = open_photo(conn)

    html =
      lv
      |> form("#avatar_url_form", user: %{avatar_url: "ftp://img.test/me.png"})
      |> render_submit()

    assert html =~ "must be an http or https URL"
    assert Dwarpal.Accounts.get_user!(user.id).avatar_url == nil
  end

  test "the photo can be removed, and an upload's path is not shown as an address", %{
    conn: conn,
    user: user
  } do
    {:ok, user} = Dwarpal.Avatars.put(user, @jpeg)
    lv = open_photo(conn)

    refute render(lv) =~ ~s(value="#{user.avatar_url}")
    assert has_element?(lv, "#remove_avatar")

    lv |> element("#remove_avatar") |> render_click()

    assert Dwarpal.Accounts.get_user!(user.id).avatar_url == nil
    assert render(lv) =~ "Profile photo removed."
  end

  test "saving the profile keeps an uploaded photo", %{conn: conn, user: user} do
    {:ok, user} = Dwarpal.Avatars.put(user, @jpeg)
    {:ok, lv, _} = live(conn, ~p"/users/settings")
    lv |> element(~s(button[phx-value-section="profile"])) |> render_click()

    lv |> form("#profile_form", user: %{name: "New Name"}) |> render_submit()

    updated = Dwarpal.Accounts.get_user!(user.id)
    assert updated.name == "New Name"
    assert updated.avatar_url == user.avatar_url
  end
end
