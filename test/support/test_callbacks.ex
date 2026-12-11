defmodule Dwarpal.TestCallbacks do
  @moduledoc false
  @behaviour Dwarpal.Callbacks

  @impl true
  def workspace_created(workspace), do: send(self(), {:workspace_created, workspace})

  # member_joined/2 and member_removed/2 are left out on purpose.
end

defmodule Dwarpal.RaisingCallbacks do
  @moduledoc false
  @behaviour Dwarpal.Callbacks

  @impl true
  def workspace_created(_workspace), do: raise("callback bug")
end
