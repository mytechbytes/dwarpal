defmodule Dwarpal.Events do
  @moduledoc """
  Tells open pages when a membership changes, so a demoted or removed user
  loses access at once instead of at the next page load.

  It uses the host's `Phoenix.PubSub`, named in `config :dwarpal, pubsub: ...`.
  With no `pubsub` set, nothing is sent and permissions are re-read on the next
  request or reconnect.

  Messages are `{:dwarpal, :membership_changed, %{workspace_id: id, user_id: id, change: change}}`
  where `change` is `:roles`, `:removed` or `:left`.
  """

  @type change :: :roles | :removed | :left | :disabled

  @doc "The topic for a workspace's membership events."
  @spec topic(Ecto.UUID.t()) :: String.t()
  def topic(workspace_id), do: "dwarpal:workspace:#{workspace_id}"

  @doc "Listens for membership events of a workspace. No-op without `pubsub`."
  @spec subscribe(Ecto.UUID.t()) :: :ok
  def subscribe(workspace_id) do
    case pubsub() do
      nil -> :ok
      server -> Phoenix.PubSub.subscribe(server, topic(workspace_id))
    end
  end

  @doc """
  Announces that an app was switched on or off in a workspace, as
  `{:dwarpal, :apps_changed, %{workspace_id: id, app: app_id, enabled: boolean}}`.
  No-op without `pubsub`.
  """
  @spec apps_changed(Ecto.UUID.t(), String.t(), boolean()) :: :ok
  def apps_changed(workspace_id, app, enabled?) do
    case pubsub() do
      nil ->
        :ok

      server ->
        message =
          {:dwarpal, :apps_changed, %{workspace_id: workspace_id, app: app, enabled: enabled?}}

        Phoenix.PubSub.broadcast(server, topic(workspace_id), message)
    end
  end

  @doc """
  Announces that a workspace's custom roles changed (RP-08), as
  `{:dwarpal, :roles_changed, %{workspace_id: id}}`, so open pages re-resolve
  the permissions of anyone holding a custom role. No-op without `pubsub`.
  """
  @spec roles_changed(Ecto.UUID.t()) :: :ok
  def roles_changed(workspace_id) do
    case pubsub() do
      nil ->
        :ok

      server ->
        message = {:dwarpal, :roles_changed, %{workspace_id: workspace_id}}
        Phoenix.PubSub.broadcast(server, topic(workspace_id), message)
    end
  end

  @doc "Announces a change. No-op without `pubsub`."
  @spec membership_changed(Ecto.UUID.t(), Ecto.UUID.t(), change()) :: :ok
  def membership_changed(workspace_id, user_id, change) do
    case pubsub() do
      nil ->
        :ok

      server ->
        message =
          {:dwarpal, :membership_changed,
           %{workspace_id: workspace_id, user_id: user_id, change: change}}

        Phoenix.PubSub.broadcast(server, topic(workspace_id), message)
    end
  end

  defp pubsub, do: Dwarpal.Config.get(:pubsub)
end
