defmodule Dwarpal.Storage.LocalTest do
  # Changes the global config (the root folder).
  use ExUnit.Case, async: false

  import Dwarpal.ConfigHelpers

  alias Dwarpal.Storage.Local

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    put_config(storage: [local: [root: dir]])
    :ok
  end

  test "stores, reads and deletes an object, creating folders as needed", %{tmp_dir: dir} do
    assert :ok = Local.put("workspaces/w1/2026/abc", "hello", "text/plain")
    assert File.read!(Path.join(dir, "workspaces/w1/2026/abc")) == "hello"
    assert {:ok, "hello"} = Local.read("workspaces/w1/2026/abc")

    assert :ok = Local.put("workspaces/w1/2026/abc", "replaced", "text/plain")
    assert {:ok, "replaced"} = Local.read("workspaces/w1/2026/abc")

    assert :ok = Local.delete("workspaces/w1/2026/abc")
    assert {:error, :not_found} = Local.read("workspaces/w1/2026/abc")
  end

  test "deleting an object that is not there is fine" do
    assert :ok = Local.delete("workspaces/w1/missing")
  end

  test "keys that could leave the root are refused", %{tmp_dir: dir} do
    for key <- [
          "../escape",
          "a/../../escape",
          "/etc/passwd",
          "",
          "a//b",
          "a/./b",
          "a\\b",
          "a/" <> <<0>>
        ] do
      assert {:error, :invalid_key} = Local.put(key, "x", "text/plain"), inspect(key)
      assert {:error, :invalid_key} = Local.read(key)
      assert {:error, :invalid_key} = Local.delete(key)
    end

    refute File.exists?(Path.join(Path.dirname(dir), "escape"))
  end

  test "it cannot make signed links" do
    assert {:error, :unsupported} = Local.signed_url("a/b", [])
  end

  @tag :tmp_dir
  test "size and download work from disk; upload links do not", %{tmp_dir: dir} do
    :ok = Local.put("a/b", "data", "text/plain")
    target = Path.join(dir, "out")

    assert {:ok, 4} = Local.size("a/b")
    assert {:error, :not_found} = Local.size("a/none")
    assert {:error, :too_large} = Local.download("a/b", target, max_bytes: 3)
    assert :ok = Local.download("a/b", target)
    assert File.read!(target) == "data"
    assert {:error, :unsupported} = Local.signed_upload_url("a/b", [])
  end
end
