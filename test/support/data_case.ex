defmodule Dwarpal.DataCase do
  @moduledoc """
  Test case for modules that touch the database. Each test runs in a sandboxed
  transaction that is rolled back at the end.
  """
  use ExUnit.CaseTemplate

  using do
    quote do
      alias Dwarpal.TestRepo
      import Dwarpal.DataCase
    end
  end

  setup tags do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Dwarpal.TestRepo, shared: not tags[:async])
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    :ok
  end
end
