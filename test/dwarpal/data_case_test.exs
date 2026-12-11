defmodule Dwarpal.DataCaseTest do
  use Dwarpal.DataCase, async: true

  test "the test database is reachable through the sandbox" do
    assert %{rows: [[1]]} = Ecto.Adapters.SQL.query!(TestRepo, "SELECT 1", [])
  end

  test "Postgres is version 15 or newer" do
    %{rows: [[version]]} = Ecto.Adapters.SQL.query!(TestRepo, "SHOW server_version_num", [])
    assert String.to_integer(version) >= 150_000
  end
end
