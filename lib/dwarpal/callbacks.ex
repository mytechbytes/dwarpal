defmodule Dwarpal.Callbacks do
  @moduledoc """
  Hooks for app events (HI-04). The host app sets a module in config and
  implements the callbacks it cares about:

      config :dwarpal, callbacks: MyApp.DwarpalCallbacks

      defmodule MyApp.DwarpalCallbacks do
        @behaviour Dwarpal.Callbacks

        @impl true
        def workspace_created(workspace), do: MyApp.Seeds.for_workspace(workspace)
      end

  A callback that raises is logged and does not undo the event that
  triggered it. Callbacks run in the caller's process, after the change is
  saved.
  """

  require Logger

  @callback workspace_created(workspace :: struct()) :: any()
  @callback member_joined(workspace :: struct(), user :: struct()) :: any()
  @callback member_removed(workspace :: struct(), user :: struct()) :: any()

  @doc """
  The host app's own personal data for `user`, merged into the account export
  (ID-16) under the `"app"` key. Return a JSON-encodable map.
  """
  @callback export_user_data(user :: struct()) :: map()

  @doc """
  Delete the host app's own rows for `user` (ID-16). Runs inside the deletion
  transaction, before Dwarpal removes the account, so returning `{:error, _}` or
  raising aborts the purge and keeps the account. Return `:ok` when done (or
  when there is nothing to delete).
  """
  @callback delete_user_data(user :: struct()) :: :ok | {:error, term()}

  @doc """
  The host app's own data for `workspace`, merged into the workspace export
  (WS-16) under the `"app"` key. Return a JSON-encodable map.
  """
  @callback export_workspace_data(workspace :: struct()) :: map()

  @doc """
  Delete the host app's own rows for `workspace` (WS-10). Runs inside the purge
  transaction, before Dwarpal removes the workspace, so returning `{:error, _}`
  or raising aborts the purge and keeps the workspace for the next run. Return
  `:ok` when done (or when there is nothing to delete).
  """
  @callback delete_workspace_data(workspace :: struct()) :: :ok | {:error, term()}

  @optional_callbacks workspace_created: 1,
                      member_joined: 2,
                      member_removed: 2,
                      export_user_data: 1,
                      delete_user_data: 1,
                      export_workspace_data: 1,
                      delete_workspace_data: 1

  @doc false
  def notify(event, args) when is_atom(event) and is_list(args) do
    webhook(event, args)

    with module when not is_nil(module) <- Dwarpal.Config.get(:callbacks),
         true <- Code.ensure_loaded?(module) and function_exported?(module, event, length(args)) do
      try do
        apply(module, event, args)
      rescue
        error ->
          Logger.error(
            "Dwarpal callback #{inspect(module)}.#{event} failed: #{Exception.message(error)}"
          )
      end
    end

    :ok
  end

  # The same moments are webhook events (WH-08).
  defp webhook(event, [%Dwarpal.Workspaces.Workspace{} = workspace, %{id: _} = user])
       when event in [:member_joined, :member_removed] do
    name = if event == :member_joined, do: "member.joined", else: "member.removed"
    Dwarpal.Webhooks.emit_own(workspace, name, %{"user_id" => user.id})
  end

  defp webhook(_event, _args), do: :ok

  @doc false
  # The host's export data, or an empty map when no module/callback is set.
  def export_user_data(user) do
    if exported?(:export_user_data, 1),
      do: Dwarpal.Config.get(:callbacks).export_user_data(user),
      else: %{}
  end

  @doc false
  # The host's workspace export data, or an empty map when no callback is set.
  def export_workspace_data(workspace) do
    if exported?(:export_workspace_data, 1),
      do: Dwarpal.Config.get(:callbacks).export_workspace_data(workspace),
      else: %{}
  end

  @doc false
  # The host's own deletion. `:ok` when there is no callback. A raised error
  # becomes `{:error, _}` so the caller can abort the purge.
  def delete_user_data(user) do
    if exported?(:delete_user_data, 1) do
      try do
        case Dwarpal.Config.get(:callbacks).delete_user_data(user) do
          :ok -> :ok
          {:error, reason} -> {:error, reason}
          other -> {:error, {:unexpected_return, other}}
        end
      rescue
        error -> {:error, error}
      end
    else
      :ok
    end
  end

  @doc false
  # The host's own workspace deletion. `:ok` when there is no callback. A raised
  # error becomes `{:error, _}` so the caller can abort the purge.
  def delete_workspace_data(workspace) do
    if exported?(:delete_workspace_data, 1) do
      try do
        case Dwarpal.Config.get(:callbacks).delete_workspace_data(workspace) do
          :ok -> :ok
          {:error, reason} -> {:error, reason}
          other -> {:error, {:unexpected_return, other}}
        end
      rescue
        error -> {:error, error}
      end
    else
      :ok
    end
  end

  defp exported?(fun, arity) do
    with module when not is_nil(module) <- Dwarpal.Config.get(:callbacks) do
      Code.ensure_loaded?(module) and function_exported?(module, fun, arity)
    else
      _ -> false
    end
  end
end
