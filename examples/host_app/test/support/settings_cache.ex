defmodule HostAppWeb.SettingsCache do
  @moduledoc false

  @doc """
  Starts a test with an empty settings cache. A settings change in the previous
  test tells the cache to reload itself from the database, and that reload can
  land in the middle of the next test and put the old value back. Waiting for
  the cache to finish first, then clearing it, removes the race.
  """
  def settle do
    if pid = Process.whereis(Dwarpal.Settings.Cache) do
      try do
        :sys.get_state(pid)
      catch
        :exit, _ -> :ok
      end
    end

    Dwarpal.Settings.reset()
  end
end
