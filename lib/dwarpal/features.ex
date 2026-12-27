defmodule Dwarpal.Features do
  @moduledoc """
  Feature flags, switched by the platform's operators without a deploy. (What a
  workspace admin switches on and off is `Dwarpal.Apps`.)

      config :dwarpal,
        features: [quotes: [name: "Quotes", description: "Quotes and estimates", default: true]]

      Dwarpal.Features.enabled?(:quotes, socket.assigns.current_scope)

  A flag's `name` and `description` may be `{Module, :function, args}`, called
  when they are shown, so they can be translated. Read them with `name/1` and
  `description/1`.

  `require_feature` answers 404, or with `redirect:` sends the person elsewhere
  with a message:

      plug :require_feature, {:quotes, redirect: "/", message: "Quotes are off."}

      live_session :quotes,
        on_mount: [{Dwarpal.Auth.LiveHooks, {:require_feature, {:quotes, redirect: "/"}}}]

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

  @doc "The flag's name, in the language of the current process."
  @spec name(atom() | String.t()) :: String.t()
  def name(flag), do: flag |> flag!() |> elem(1) |> Keyword.fetch!(:name) |> text()

  @doc "The flag's description, or `nil`."
  @spec description(atom() | String.t()) :: String.t() | nil
  def description(flag), do: flag |> flag!() |> elem(1) |> Keyword.get(:description) |> text()

  defp text({module, function, args}), do: apply(module, function, args)
  defp text(value), do: value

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
  the default applies again. Needs `platform_features:manage` (for one
  workspace, `feature_workspace_permission`), and is audited as
  `feature.changed` (FF-07).
  """
  @spec put(Scope.t(), atom() | String.t(), boolean() | nil, keyword()) ::
          :ok | {:error, :forbidden}
  def put(%Scope{} = scope, flag, value, opts \\ []) when value in [true, false, nil] do
    {name, _} = flag!(flag)
    workspace_id = workspace_id(opts[:workspace])

    permission =
      if workspace_id,
        do: Dwarpal.Config.get(:feature_workspace_permission),
        else: @permission

    if Dwarpal.platform_can?(scope, permission) do
      save(scope.user, name, workspace_id, value)
    else
      {:error, :forbidden}
    end
  end

  @doc """
  Writes a switch that was set elsewhere, for a migration script; it checks no
  one's permission. Pass `workspace:` for one workspace's.
  """
  @spec import_switch(atom() | String.t(), boolean(), keyword()) :: :ok
  def import_switch(flag, value, opts \\ []) when is_boolean(value) do
    {name, _} = flag!(flag)
    save(nil, name, workspace_id(opts[:workspace]), value)
  end

  defp save(actor, name, workspace_id, value) do
    {:ok, _} =
      Tenant.system(fn ->
        repo().transaction(fn -> write(actor, name, workspace_id, value) end)
      end)

    changed()
  end

  @doc """
  A plug: `plug :require_feature, :quotes`. When the flag is off it answers 404,
  or, given `{:quotes, redirect: path, message: text}`, redirects with the
  message as an error flash. `message` may be an MFA.
  """
  @spec require_feature(Plug.Conn.t(), atom() | String.t() | {atom(), keyword()}) ::
          Plug.Conn.t()
  def require_feature(conn, {flag, opts}) do
    cond do
      enabled?(flag, conn.assigns[:current_scope]) ->
        conn

      path = opts[:redirect] ->
        conn
        |> Phoenix.Controller.fetch_flash()
        |> Phoenix.Controller.put_flash(:error, off_message(opts))
        |> Phoenix.Controller.redirect(to: path)
        |> Plug.Conn.halt()

      true ->
        raise NotFoundError
    end
  end

  def require_feature(conn, flag), do: require_feature(conn, {flag, []})

  @doc false
  def off_message(opts), do: text(opts[:message]) || "That feature is switched off."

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

  defp write(actor, name, workspace_id, value) do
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
        actor: actor,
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
