defmodule DwarpalTest do
  use ExUnit.Case, async: true

  test "the application is started" do
    assert Process.whereis(Dwarpal.Supervisor)
  end
end
