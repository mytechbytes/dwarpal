defmodule @@WEB_MODULE@@.WorkspaceExportController do
  @moduledoc false
  # The downloads of a workspace's lists. Each one takes the search, filters and
  # sort of its screen from the address, and filters the way the screen does.

  use @@WEB_MODULE@@, :controller

  alias Dwarpal.{ApiKeys, Apps, Audit, Departments, Invitations, Members, Webhooks}
  alias Dwarpal.Accounts.User
  alias Dwarpal.Departments.Members, as: DepartmentMembers
  alias Dwarpal.Departments.Reporting
  alias @@WEB_MODULE@@.{ExportFile, ListParams}
  alias @@WEB_MODULE@@.WorkspaceLive
  alias Dwarpal.Workspaces.{CustomDomain, CustomDomains, Domain, Domains}

  @lists ~w(members invitations departments department_members roles domains custom_domains
            apps api_keys webhooks audit)

  def show(conn, %{"list" => list, "template" => _} = params) when list in @lists do
    if list in ~w(members invitations departments department_members roles),
      do: ExportFile.template(conn, list, params),
      else: raise(Dwarpal.Workspaces.NotFoundError)
  end

  def show(conn, %{"list" => list} = params) when list in @lists do
    if list in ~w(departments department_members) and not Departments.enabled?(),
      do: raise(Dwarpal.Workspaces.NotFoundError)

    scope = conn.assigns.current_scope
    name = "#{String.replace(list, "_", "-")}-#{scope.workspace.slug}"
    ExportFile.download(conn, list, params, name, fn -> data(list, scope, params) end)
  end

  def show(_conn, _params), do: raise(Dwarpal.Workspaces.NotFoundError)

  # The columns of the lists that can be imported are the ones an import reads,
  # so they are not translated.

  defp data("members", scope, params) do
    departments? = Departments.enabled?()
    primaries = if departments?, do: DepartmentMembers.primaries(scope), else: %{}
    ids = if departments?, do: DepartmentMembers.department_ids(scope), else: %{}
    managers = if departments?, do: Reporting.manager_ids(scope), else: %{}
    members = Members.list(scope)
    by_id = Map.new(members, &{&1.id, &1})

    filters = %{
      q: q(params),
      roles: ListParams.list(params["role"]),
      departments: ListParams.list(params["department"]),
      sort: ListParams.sort(params)
    }

    rows =
      for member <- WorkspaceLive.Members.matching(members, filters, ids) do
        email = member.user.email || member.user.contact_email
        manager = by_id[managers[member.id]]
        primary = primaries[member.user_id]

        [
          email,
          member.user.name,
          member.roles,
          if(User.can_sign_in?(member.user), do: "yes", else: "no"),
          primary && primary.department.name,
          manager && (manager.user.name || User.label(manager.user)),
          if(member.login_disabled_at, do: "off", else: "on")
        ]
      end

    {gettext("Members"), ~w(email name roles sign_in department manager access), rows}
  end

  defp data("invitations", scope, params) do
    invitations =
      case Invitations.list(scope) do
        {:ok, invitations} -> invitations
        {:error, _} -> []
      end

    filters = %{
      q: q(params),
      statuses: ListParams.list(params["status"]),
      roles: ListParams.list(params["role"]),
      sort: ListParams.sort(params)
    }

    rows =
      for invitation <- WorkspaceLive.Invitations.matching(invitations, filters) do
        [
          invitation.email,
          invitation.roles,
          Atom.to_string(Invitations.Invitation.status(invitation))
        ]
      end

    {gettext("Invitations"), ~w(email roles status), rows}
  end

  defp data("departments", scope, params) do
    status =
      case params["status"] do
        "archived" -> :archived
        "all" -> :all
        _ -> :active
      end

    counts = DepartmentMembers.counts(scope)
    by_id = scope |> Departments.list(status: :all) |> Map.new(&{&1.id, &1})
    needle = String.downcase(q(params))

    rows =
      scope
      |> Departments.tree(status: status)
      |> flatten()
      |> Enum.filter(fn d ->
        needle == "" or String.contains?(String.downcase("#{d.name} #{d.code}"), needle)
      end)
      |> Enum.map(fn d ->
        parent = by_id[d.parent_id]

        [
          d.name,
          d.code,
          parent && (parent.code || parent.name),
          Map.get(counts, d.id, 0),
          if(Departments.Department.archived?(d), do: "archived", else: "active")
        ]
      end)

    {gettext("Departments"), ~w(name code parent people status), rows}
  end

  defp data("department_members", scope, params) do
    case Departments.get(scope, params["department_id"]) do
      {:ok, department} ->
        people =
          scope
          |> DepartmentMembers.list(department.id, include_descendants: params["sub"] == "1")
          |> ListParams.sort_rows(ListParams.sort(params), %{
            "name" => &(&1.membership.user.name || User.label(&1.membership.user))
          })

        rows =
          for person <- people do
            user = person.membership.user

            [
              user.email || user.contact_email,
              user.name,
              person.role.name,
              if(person.is_primary, do: "yes", else: "no"),
              person.department.name
            ]
          end

        {department.name, ~w(email name role primary department), rows}

      {:error, _} ->
        raise Dwarpal.Workspaces.NotFoundError
    end
  end

  defp data("roles", scope, params) do
    defs = %{"type" => ~w(built-in custom), "permission" => Dwarpal.Permissions.catalog()}
    state = ListParams.parse(params, defs)

    rows =
      for role <- WorkspaceLive.Roles.matching(scope, Dwarpal.Roles.allow_custom?(), state) do
        permissions = if role.permissions == :all, do: "all", else: role.permissions
        [role.name, permissions, if(role.custom, do: "custom", else: "built-in")]
      end

    {gettext("Roles"), ~w(name permissions type), rows}
  end

  defp data("domains", scope, params) do
    state = ListParams.parse(params, %{"status" => ~w(verified pending)})

    domains =
      case Domains.list(scope) do
        {:ok, domains} -> domains
        {:error, _} -> []
      end

    rows =
      for domain <- WorkspaceLive.Domains.matching(domains, state) do
        [
          domain.domain,
          if(Domain.verified?(domain), do: gettext("Verified"), else: gettext("Pending")),
          if(Domain.verified?(domain) and domain.auto_join, do: domain.join_role),
          if(domain.include_subdomains, do: gettext("Yes"), else: gettext("No"))
        ]
      end

    {gettext("Domains"),
     [gettext("Domain"), gettext("Status"), gettext("Auto-join"), gettext("Include subdomains")],
     rows}
  end

  defp data("custom_domains", scope, params) do
    state = ListParams.parse(params, %{"status" => ~w(verified pending)})

    domains =
      case CustomDomains.list(scope) do
        {:ok, domains} -> domains
        {:error, _} -> []
      end

    rows =
      for domain <- WorkspaceLive.CustomDomains.matching(domains, state) do
        [
          domain.host,
          if(CustomDomain.verified?(domain), do: gettext("Verified"), else: gettext("Pending"))
        ]
      end

    {gettext("Custom domains"), [gettext("Hostname"), gettext("Status")], rows}
  end

  defp data("apps", scope, params) do
    state = ListParams.parse(params, %{"status" => ~w(on off)})

    rows =
      for app <- WorkspaceLive.Apps.matching(Apps.list(scope), state) do
        [app.name, if(app.enabled?, do: gettext("On"), else: gettext("Off"))]
      end

    {gettext("Apps"), [gettext("App"), gettext("Status")], rows}
  end

  # Never the secret: only what the screen shows.
  defp data("api_keys", scope, params) do
    state = ListParams.parse(params, %{})

    rows =
      for key <- WorkspaceLive.ApiKeys.matching(ApiKeys.list(scope), state) do
        [
          key.name,
          key.key_id,
          key.scopes,
          if(key.enabled, do: gettext("On"), else: gettext("Off")),
          key.last_used_at,
          key.expires_at
        ]
      end

    {gettext("API keys"),
     [
       gettext("Name"),
       gettext("Key ID"),
       gettext("Permissions"),
       gettext("Status"),
       gettext("Last used"),
       gettext("Expires")
     ], rows}
  end

  # Never the signing secret.
  defp data("webhooks", scope, params) do
    state = ListParams.parse(params, %{})

    rows =
      for endpoint <- WorkspaceLive.Webhooks.matching(Webhooks.list_endpoints(scope), state) do
        [
          endpoint.url,
          endpoint.events,
          if(endpoint.enabled, do: gettext("On"), else: gettext("Off"))
        ]
      end

    {gettext("Webhooks"), [gettext("Address"), gettext("Events"), gettext("Status")], rows}
  end

  defp data("audit", scope, params) do
    filters = WorkspaceLive.Audit.filters(params, Dwarpal.TimeZones.for_scope(scope))

    events =
      Audit.list(
        scope,
        [sort: ListParams.sort(params), limit: ExportFile.max_rows()] ++ filters
      )

    rows =
      for event <- events do
        [
          event.inserted_at,
          event.action,
          actor(event),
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
  end

  defp actor(%{actor: %User{email: email}}), do: email
  defp actor(event), do: event.actor_id

  defp flatten(nodes) do
    Enum.flat_map(nodes, fn %{department: department, children: children} ->
      [department | flatten(children)]
    end)
  end

  defp q(params), do: params["q"] |> to_string() |> String.trim()
end
