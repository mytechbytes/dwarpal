defmodule @@WEB_MODULE@@.ExportController do
  @moduledoc false
  # The downloads of the platform's lists. Each one takes the search, filters and
  # sort of its screen from the address.

  use @@WEB_MODULE@@, :controller

  alias Dwarpal.{Accounts, Admin, Audit}
  alias @@WEB_MODULE@@.{ExportFile, ListParams}

  import Dwarpal.Workspaces.Plugs, only: [require_platform_two_factor: 2]

  plug(:require_platform_two_factor)

  def show(conn, %{"list" => "users"} = params) do
    scope = conn.assigns.current_scope

    ExportFile.download(conn, "platform_users", params, "users", fn ->
      users =
        Admin.search_users(scope, q(params),
          status: statuses(params, ~w(suspended locked)),
          sort: ListParams.sort(params),
          limit: ExportFile.max_rows()
        )

      rows =
        for user <- users do
          [
            Accounts.User.label(user),
            user.name,
            date(user.inserted_at),
            [
              if(Accounts.suspended?(user), do: gettext("Suspended")),
              if(Accounts.locked?(user), do: gettext("Locked"))
            ]
            |> Enum.reject(&is_nil/1)
          ]
        end

      {gettext("Users"),
       [gettext("Email"), gettext("Name"), gettext("Joined"), gettext("Status")], rows}
    end)
  end

  def show(conn, %{"list" => "workspaces"} = params) do
    scope = conn.assigns.current_scope

    ExportFile.download(conn, "platform_workspaces", params, "workspaces", fn ->
      workspaces =
        Admin.search_workspaces(scope, q(params),
          status: statuses(params, ~w(suspended deleted)),
          sort: ListParams.sort(params),
          limit: ExportFile.max_rows()
        )

      rows =
        for workspace <- workspaces do
          [
            workspace.name,
            workspace.slug,
            date(workspace.inserted_at),
            if(workspace.deleted_at, do: gettext("Deleted"), else: workspace.status)
          ]
        end

      {gettext("Workspaces"),
       [gettext("Name"), gettext("Address"), gettext("Created"), gettext("Status")], rows}
    end)
  end

  def show(conn, %{"list" => "roles"} = params) do
    scope = conn.assigns.current_scope

    ExportFile.download(conn, "platform_roles", params, "platform-staff", fn ->
      needle = String.downcase(q(params))

      rows =
        scope
        |> Admin.list_staff()
        |> Enum.filter(fn user ->
          String.contains?(
            String.downcase("#{user.email} #{Enum.join(user.platform_roles, " ")}"),
            needle
          )
        end)
        |> ListParams.sort_rows(ListParams.sort(params), %{"email" => & &1.email})
        |> Enum.map(&[&1.email, &1.platform_roles])

      {gettext("Platform staff"), [gettext("Email"), gettext("Roles")], rows}
    end)
  end

  def show(conn, %{"list" => "audit"} = params) do
    scope = conn.assigns.current_scope

    ExportFile.download(conn, "platform_audit", params, "platform-audit", fn ->
      events =
        Audit.list_platform(scope, sort: ListParams.sort(params), limit: ExportFile.max_rows())

      actors = actors(scope, events)

      rows =
        for event <- events do
          [
            event.inserted_at,
            event.action,
            actors[event.actor_id] || event.actor_id,
            event.ip,
            if(event.metadata in [nil, %{}], do: "", else: Jason.encode!(event.metadata))
          ]
        end

      {gettext("Audit log"),
       [
         gettext("Time"),
         gettext("Action"),
         gettext("Actor"),
         gettext("IP address"),
         gettext("Details")
       ], rows}
    end)
  end

  def show(_conn, _params), do: raise(Dwarpal.Workspaces.NotFoundError)

  # Who did it, for those who may look people up.
  defp actors(scope, events) do
    ids = events |> Enum.map(& &1.actor_id) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    if Dwarpal.platform_can?(scope, "platform_users:read") do
      Map.new(ids, fn id ->
        user = Admin.get_user(scope, id)
        {id, user && user.email}
      end)
    else
      %{}
    end
  end

  defp q(params), do: params["q"] |> to_string() |> String.trim()

  defp statuses(params, allowed),
    do: params["status"] |> ListParams.list() |> Enum.filter(&(&1 in allowed))

  defp date(at), do: Calendar.strftime(at, "%Y-%m-%d")
end
