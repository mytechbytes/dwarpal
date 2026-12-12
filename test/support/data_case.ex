defmodule Dwarpal.DataCase do
  @moduledoc """
  Test case for modules that touch the database. Each test runs in a sandboxed
  transaction that is rolled back at the end.
  """
  use ExUnit.CaseTemplate

  using do
    quote do
      alias Dwarpal.TestRepo
      import Ecto.Query
      import Ecto.Changeset, only: [get_change: 2]
      import Dwarpal.DataCase
    end
  end

  setup tags do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Dwarpal.TestRepo, shared: not tags[:async])
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    # The settings cache is global, but each test's rows are rolled back, so
    # clear it before and after so a write in one test cannot leak into another.
    Dwarpal.Settings.reset()
    on_exit(&Dwarpal.Settings.reset/0)
    :ok
  end

  @doc """
  Turns changeset errors into a map of messages.

      assert %{password: ["too short"]} = errors_on(changeset)
  """
  def errors_on(%Ecto.Changeset{} = changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end
end
