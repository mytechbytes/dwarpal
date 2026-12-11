defmodule HostApp.DwarpalConfigTest do
  use ExUnit.Case, async: true

  test "Dwarpal boots with the host app's config" do
    assert Dwarpal.Config.get(:repo) == HostApp.Repo
    assert Dwarpal.Config.get([:workspace, :label]) == "Workspace"
  end
end
