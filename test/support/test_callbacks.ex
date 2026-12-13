defmodule Dwarpal.TestCallbacks do
  @moduledoc false
  @behaviour Dwarpal.Callbacks

  @impl true
  def workspace_created(workspace), do: send(self(), {:workspace_created, workspace})

  @impl true
  def export_user_data(user), do: %{"host_id" => user.id}

  @impl true
  def delete_user_data(user) do
    send(self(), {:delete_user_data, user.id})
    :ok
  end

  @impl true
  def delete_workspace_data(workspace) do
    send(self(), {:delete_workspace_data, workspace.id})
    :ok
  end

  # member_joined/2 and member_removed/2 are left out on purpose.
end

defmodule Dwarpal.FailingWorkspaceDeleteCallbacks do
  @moduledoc false
  @behaviour Dwarpal.Callbacks

  @impl true
  def delete_workspace_data(_workspace), do: {:error, :host_said_no}
end

defmodule Dwarpal.RaisingWorkspaceDeleteCallbacks do
  @moduledoc false
  @behaviour Dwarpal.Callbacks

  @impl true
  def delete_workspace_data(_workspace), do: raise("boom")
end

defmodule Dwarpal.RaisingCallbacks do
  @moduledoc false
  @behaviour Dwarpal.Callbacks

  @impl true
  def workspace_created(_workspace), do: raise("callback bug")
end
