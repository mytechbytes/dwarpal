defmodule Dwarpal.Announcements do
  @moduledoc """
  A short message to everyone who is signed in, or to the people of one
  workspace. There is at most one of each; a new one replaces the old.

  Kept in the runtime settings store, so showing them costs no query and a
  change reaches every node.
  """

  alias Dwarpal.{Audit, Scope, Settings}

  @permission "platform_settings:manage"
  @prefix "announcement:"
  @max 500

  @doc "The messages for someone in `workspace` (or in none), the general one first."
  @spec current(struct() | Ecto.UUID.t() | nil) :: [String.t()]
  def current(workspace \\ nil) do
    [get(nil), workspace && get(workspace)] |> Enum.filter(&is_binary/1)
  end

  @doc "The general message, or one workspace's, or `nil`."
  @spec get(struct() | Ecto.UUID.t() | nil) :: String.t() | nil
  def get(workspace \\ nil), do: Settings.internal_get(key(workspace))

  @doc "Every message, as `{nil | workspace_id, message}`."
  @spec list() :: [{Ecto.UUID.t() | nil, String.t()}]
  def list do
    for {@prefix <> target, message} <- Settings.internal_list(@prefix) do
      {if(target == "all", do: nil, else: target), message}
    end
    |> Enum.sort_by(fn {target, _} -> target || "" end)
  end

  @doc """
  Sets the message, for everyone or with `workspace:` for one workspace. Needs
  `platform_settings:manage`; audited as `announcement.changed`.
  """
  @spec put(Scope.t(), String.t(), keyword()) :: :ok | {:error, :forbidden | :invalid}
  def put(%Scope{} = scope, message, opts \\ []) when is_binary(message) do
    message = String.trim(message)

    cond do
      not Dwarpal.platform_can?(scope, @permission) ->
        {:error, :forbidden}

      message == "" or String.length(message) > @max ->
        {:error, :invalid}

      true ->
        Settings.internal_put(key(opts[:workspace]), message)
        audit(scope, opts[:workspace], message)
    end
  end

  @doc "Takes a message down."
  @spec delete(Scope.t(), keyword()) :: :ok | {:error, :forbidden}
  def delete(%Scope{} = scope, opts \\ []) do
    if Dwarpal.platform_can?(scope, @permission) do
      Settings.internal_delete(key(opts[:workspace]))
      audit(scope, opts[:workspace], nil)
    else
      {:error, :forbidden}
    end
  end

  defp key(nil), do: @prefix <> "all"
  defp key(%{id: id}), do: @prefix <> id
  defp key(id) when is_binary(id), do: @prefix <> id

  defp audit(scope, workspace, message) do
    Audit.log("announcement.changed",
      actor: scope.user,
      workspace: id(workspace),
      metadata: %{"message" => message}
    )

    :ok
  end

  defp id(%{id: id}), do: id
  defp id(id), do: id
end
