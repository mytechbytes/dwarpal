defmodule HostAppWeb.AvatarControllerTest do
  use HostAppWeb.ConnCase, async: true

  import Dwarpal.TestHelpers

  @png <<0x89, "PNG\r\n", 0x1A, "\n", 0, 0, 0, 13, "IHDR", 0::size(200)>>

  test "serves an uploaded picture, cached and not sniffed", %{conn: conn} do
    user = confirmed_user_fixture()
    {:ok, user} = Dwarpal.Avatars.put(user, @png)

    conn = get(conn, user.avatar_url)

    assert response(conn, 200) == @png
    assert [type] = get_resp_header(conn, "content-type")
    assert type =~ "image/png"
    assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
    assert [cache] = get_resp_header(conn, "cache-control")
    assert cache =~ "immutable"
  end

  test "is 404 for a name that was never stored or is not a stored name", %{conn: conn} do
    user = confirmed_user_fixture()

    assert get(conn, "/avatars/#{user.id}/#{String.duplicate("a", 32)}.png").status == 404
    assert get(conn, "/avatars/#{user.id}/..%2F..%2Fmix.exs").status == 404
    assert get(conn, "/avatars/not-an-id/#{String.duplicate("a", 32)}.png").status == 404
  end
end
