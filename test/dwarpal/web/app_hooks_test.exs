defmodule Dwarpal.Web.AppHooksTest do
  use ExUnit.Case, async: false

  alias Dwarpal.Web.AppHooks

  defmodule Mark do
    def on_mount(argument, _params, _session, socket),
      do: {:cont, %{socket | seen: socket.seen ++ [argument]}}
  end

  defmodule Stop do
    def on_mount(:default, _params, _session, socket), do: {:halt, %{socket | seen: [:stopped]}}
  end

  setup do
    before = Application.get_env(:dwarpal, :web)

    on_exit(fn ->
      if before,
        do: Application.put_env(:dwarpal, :web, before),
        else: Application.delete_env(:dwarpal, :web)

      Dwarpal.Config.load!()
    end)
  end

  defp mount(hooks) do
    Application.put_env(:dwarpal, :web, on_mount: hooks)
    Dwarpal.Config.load!()
    AppHooks.on_mount(:default, %{}, %{}, %{seen: []})
  end

  test "runs the app's hooks in order, and nothing without any" do
    assert mount([]) == {:cont, %{seen: []}}
    assert mount([{Mark, :first}, Mark]) == {:cont, %{seen: [:first, :default]}}
  end

  test "stops at a hook that halts" do
    assert mount([Stop, Mark]) == {:halt, %{seen: [:stopped]}}
  end
end
