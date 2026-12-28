defmodule Dwarpal.TimeZones do
  @moduledoc """
  Time zone names and day boundaries, from Postgres's own zone database, so no
  time zone package is needed.
  """

  import Ecto.Query, only: [from: 2]

  alias Dwarpal.Scope
  alias Dwarpal.Workspaces.{Membership, Workspace}

  @utc "Etc/UTC"

  @doc """
  The zone to show times in: the person's own, else the current workspace's,
  else the one they last opened, else `profile: [default_time_zone:]`.
  """
  @spec for_scope(Scope.t()) :: String.t()
  def for_scope(%Scope{user: %{time_zone: zone}}) when is_binary(zone), do: zone
  def for_scope(%Scope{workspace: %{time_zone: zone}}) when is_binary(zone), do: zone

  def for_scope(%Scope{user: %{id: user_id, last_workspace_id: id}}) when is_binary(id) do
    query =
      from w in Workspace,
        join: m in Membership,
        on: m.workspace_id == w.id and m.user_id == ^user_id,
        where: w.id == ^id,
        select: w.time_zone

    Dwarpal.Tenant.system(fn -> repo().one(query) end) || default()
  end

  def for_scope(%Scope{}), do: default()

  defp default, do: Dwarpal.Config.get([:profile, :default_time_zone])

  @doc false
  def validate_time_zone(changeset) do
    Ecto.Changeset.validate_change(changeset, :time_zone, fn :time_zone, zone ->
      cond do
        not Dwarpal.Config.Schema.valid_time_zone?(zone) ->
          [time_zone: "must look like Area/City"]

        not known?(zone) ->
          [time_zone: "is not a known time zone"]

        true ->
          []
      end
    end)
  end

  @doc "True when Postgres knows a zone by this name."
  @spec known?(String.t()) :: boolean()
  def known?(zone) do
    %{num_rows: rows} =
      repo().query!("SELECT 1 FROM pg_catalog.pg_timezone_names WHERE name = $1", [zone])

    rows > 0
  end

  @doc """
  The instant at which clocks in `zone` show `date` and `time`. A zone that is
  not known, such as one saved before names were checked, reads as UTC.
  """
  @spec to_utc(Date.t(), Time.t(), String.t()) :: DateTime.t()
  def to_utc(%Date{} = date, %Time{} = time, zone) do
    if zone != @utc and known?(zone) do
      %{rows: [[instant]]} =
        repo().query!("SELECT ($1::date + $2::time) AT TIME ZONE $3", [date, time, zone])

      instant
    else
      DateTime.new!(date, time, @utc)
    end
  end

  defp repo, do: Dwarpal.Config.get(:repo)
end
