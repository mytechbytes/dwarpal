defmodule Dwarpal.AvatarsTest do
  # Shares the in-memory storage with other tests.
  use Dwarpal.DataCase, async: false

  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, Avatars}

  @png <<0x89, "PNG\r\n", 0x1A, "\n", 0, 0, 0, 13, "IHDR", 0::size(200)>>
  @jpeg <<0xFF, 0xD8, 0xFF, 0xE0, 0::size(200)>>

  setup do
    %{user: confirmed_user_fixture()}
  end

  test "stores a picture and points avatar_url at it", %{user: user} do
    assert {:ok, user} = Avatars.put(user, @jpeg)
    assert user.avatar_url =~ ~r/^\/avatars\/#{user.id}\/[0-9a-f]{32}\.jpg$/
    assert Avatars.uploaded?(user.avatar_url)

    [_, _, id, name] = String.split(user.avatar_url, "/")
    assert {:ok, @jpeg, "image/jpeg"} = Avatars.read(id, name)
  end

  test "a new picture replaces the old one and deletes its file", %{user: user} do
    {:ok, first} = Avatars.put(user, @jpeg)
    [_, _, id, old] = String.split(first.avatar_url, "/")
    {:ok, second} = Avatars.put(first, @png)

    assert second.avatar_url != first.avatar_url
    assert {:error, :not_found} = Avatars.read(id, old)
  end

  test "refuses empty, huge and non-image data", %{user: user} do
    assert {:error, :empty} = Avatars.put(user, <<>>)

    assert {:error, :too_large} =
             Avatars.put(user, @png <> :binary.copy(<<0>>, Avatars.max_bytes()))

    assert {:error, :type_not_allowed} = Avatars.put(user, "<svg onload=alert(1)>")
    assert {:error, :type_not_allowed} = Avatars.put(user, "GIF89a" <> <<0::size(96)>>)
    assert Accounts.get_user!(user.id).avatar_url == nil
  end

  test "read only accepts names it made", %{user: user} do
    assert {:error, :not_found} = Avatars.read(user.id, "../../x")
    assert {:error, :not_found} = Avatars.read("nope", String.duplicate("a", 32) <> ".png")
  end

  test "remove clears the picture and its file", %{user: user} do
    {:ok, user} = Avatars.put(user, @png)
    [_, _, id, name] = String.split(user.avatar_url, "/")

    assert {:ok, %{avatar_url: nil}} = Avatars.remove(user)
    assert {:error, :not_found} = Avatars.read(id, name)
  end

  test "an empty address field keeps an uploaded picture, a web address replaces it", %{
    user: user
  } do
    {:ok, user} = Avatars.put(user, @png)

    keep = %{
      "name" => "A",
      "locale" => user.locale,
      "time_zone" => user.time_zone,
      "avatar_url" => ""
    }

    assert {:ok, same} = Accounts.update_user_profile(user, keep)
    assert same.avatar_url == user.avatar_url

    [_, _, id, name] = String.split(user.avatar_url, "/")

    assert {:ok, other} =
             Accounts.update_user_profile(same, %{keep | "avatar_url" => "https://x.test/a.png"})

    assert other.avatar_url == "https://x.test/a.png"
    assert {:error, :not_found} = Avatars.read(id, name)
  end

  test "a hand-typed local path is not accepted as an address", %{user: user} do
    attrs = %{
      "locale" => user.locale,
      "time_zone" => user.time_zone,
      "avatar_url" => "/avatars/x/y.png"
    }

    assert {:error, changeset} = Accounts.update_user_profile(user, attrs)
    assert %{avatar_url: [_]} = errors_on(changeset)
  end
end
