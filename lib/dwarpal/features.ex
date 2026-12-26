defmodule Dwarpal.Features do
  @moduledoc """
  Feature flags, switched by the platform's operators without a deploy. (What a
  workspace admin switches on and off is `Dwarpal.Apps`.)

      config :dwarpal,
        features: [quotes: [name: "Quotes", description: "Quotes and estimates", default: true]]

      Dwarpal.Features.enabled?(:quotes, socket.assigns.current_scope)

  A flag is resolved in this order (FF-03): switched off globally means off
  everywhere; then the workspace's override; then the global value, or else the
  config default. Guard a route with `require_feature/2` and a live page with
  `{Dwarpal.Auth.LiveHooks, {:require_feature, :quotes}}`; both answer 404 when
  it is off.
  """

  import Ecto.Query

  alias Dwarpal.Features.{Cache, Flag}
  alias Dwarpal.{Audit, Scope, Tenant}
  alias Dwarpal.Workspaces.{NotFoundError, Workspace}

  @permission "platform_features:manage"
  @topic "dwarpal:features"

  @type target :: nil | Scope.t() | Workspace.t() | Ecto.UUID.t()

  defp repo, do: Dwarpal.Config.get(:repo)

  @doc false
  def topic, do: @topic

  @doc "The declared flags as `{id, [name:, description:, default:]}`."
  @spec flags() :: keyword()
  def flags, do: Dwarpal.Config.get(:features)

  @doc """
  True when the flag is on, for a workspace (or a scope's workspace) if one is
  given (FF-02). Raises `ArgumentError` on an undeclared flag.
  """
  @spec enabled?(atom() | String.t(), target()) :: boolean()
  def enabled?(flag, target \\ nil) do
    {name, opts} = flag!(flag)
    switched = switched()

    case Map.fetch(switched, {name, nil}) do
      {:ok, false} ->
        false

      global ->
        default =
          case global do
            {:ok, value} -> value
            :error -> Keyword.get(opts, :default, false)
          end

        Map.get(switched, {name, workspace_id(target)}, default)
    end
  end

  @doc """
  What has been switched: the global value and each workspace's override, as
  `%{global: boolean | nil, workspaces: %{id => boolean}}`.
  """
  @spec state(atom() | String.t()) :: %{global: boolean() | nil, workspaces: map()}
  def state(flag) do
    {name, _} = flag!(flag)
    switched = switched()

    %{
      global: Map.get(switched, {name, nil}),
      workspaces: for({{^name, id}, on?} <- switched, id != nil, into: %{}, do: {id, on?})
    }
  end

  @doc "The workspaces that have their own setting for the flag, by name, with that setting."
  @spec overrides(atom() | String.t()) :: [{Workspace.t(), boolean()}]
  def overrides(flag) do
    %{workspaces: overrides} = state(flag)
    ids = Map.keys(overrides)

    Tenant.system(fn ->
      repo().all(from w in Workspace, where: w.id in ^ids, order_by: w.name)
    end)
    |> Enum.map(&{&1, Map.fetch!(overrides, &1.id)})
  end

  @doc """
  Switches a flag, globally or for `workspace:`. `nil` removes what was set, so
  the default applies again. Needs `platform_features:manage`, and is audited as
  `feature.changed` (FF-07).
  """
  @spec put(Scope.t(), atom() | String.t(), boolean() | nil, keyword()) ::
          :ok | {:error, :forbidden}
  def put(%Scope{} = scope, flag, value, opts \\ []) when value in [true, false, nil] do
    {name, _} = flag!(flag)
    workspace_id = workspace_id(opts[:workspace])

    if Dwarpal.platform_can?(scope, @permission) do
      {:ok, _} =
        Tenant.system(fn ->
          repo().transaction(fn -> write(scope, name, workspace_id, value) end)
        end)

      changed()
    else
      {:error, :forbidden}
    end
  end

  @doc "A plug: `plug :require_feature, :quotes`. Answers 404 when the flag is off."
  @spec require_feature(Plug.Conn.t(), atom() | String.t()) :: Plug.Conn.t()
  def require_feature(conn, flag) do
    if enabled?(flag, conn.assigns[:current_scope]), do: conn, else: raise(NotFoundError)
  end

  @doc false
  # For tests and `changed/0`: the next read asks the database again.
  def reset, do: Cache.clear()

  defp changed do
    Cache.clear()

    with server when server != nil <- Dwarpal.Config.get(:pubsub) do
      Phoenix.PubSub.broadcast(server, @topic, {:dwarpal, :features_changed})
    end

    :ok
  end

  defp write(scope, name, workspace_id, value) do
    query = where(Flag, name: ^name)

    query =
      if workspace_id,
        do: where(query, workspace_id: ^workspace_id),
        else: where(query, [f], is_nil(f.workspace_id))

    row = repo().one(query)
    old = row && row.enabled

    cond do
      old == value -> :ok
      is_nil(value) -> repo().delete!(row)
      row -> row |> Ecto.Changeset.change(enabled: value) |> repo().update!()
      true -> repo().insert!(%Flag{name: name, workspace_id: workspace_id, enabled: value})
    end

    if old != value do
      Audit.log("feature.changed",
        actor: scope.user,
        workspace: workspace_id,
        metadata: %{"feature" => name, "old" => old, "new" => value}
      )
    end
  end

  defp switched do
    Cache.fetch(fn ->
      Tenant.system(fn -> repo().all(Flag) end)
      |> Map.new(&{{&1.name, &1.workspace_id}, &1.enabled})
    end)
  end

  defp flag!(flag) do
    name = to_string(flag)

    case Enum.find(flags(), fn {id, _} -> Atom.to_string(id) == name end) do
      {_, opts} -> {name, opts}
      nil -> raise ArgumentError, "undeclared feature flag: #{inspect(flag)}"
    end
  end

  defp workspace_id(nil), do: nil
  defp workspace_id(%Scope{workspace: workspace}), do: workspace_id(workspace)
  defp workspace_id(%{id: id}), do: id
  defp workspace_id(id) when is_binary(id), do: id
end
