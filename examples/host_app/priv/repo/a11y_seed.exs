# A confirmed user with a workspace and 25 other members, for the accessibility
# check (scripts/a11y). Safe to run again.
#
#     mix run priv/repo/a11y_seed.exs

alias Dwarpal.{Accounts, Workspaces}

email = "a11y@example.com"
password = "a-long-valid-password"

user =
  case Accounts.get_user_by_email(email) do
    nil ->
      {:ok, user} =
        Accounts.register_user(%{email: email, password: password, name: "Access Check"})

      {:ok, user} = user |> Accounts.User.confirm_changeset() |> HostApp.Repo.update()
      user

    user ->
      user
  end

workspace =
  Workspaces.get_workspace_by_slug("a11y") ||
    (
      {:ok, workspace} = Workspaces.create_workspace(user, %{name: "Access Check", slug: "a11y"})
      workspace
    )

# Other members, so the members list has rows to act on, a second page and
# every role to filter by. The check opens row menus and the roles drawer.
roles = ["member", "member", "viewer", "admin", "member"]

names =
  ~w(Ana Ben Cy Dee Eli Fay Gus Hal Ivy Jay Kim Lee Max Nia Oz Pat Quin Ray Sam Tia Uma Vic Wes Xi Yan)

for {name, n} <- Enum.with_index(names) do
  member_email = "member#{n}@example.com"

  unless Accounts.get_user_by_email(member_email) do
    {:ok, member} =
      Accounts.register_user(%{email: member_email, password: password, name: "#{name} Test"})

    {:ok, member} = member |> Accounts.User.confirm_changeset() |> HostApp.Repo.update()

    Dwarpal.Tenant.system(fn ->
      HostApp.Repo.insert!(%Dwarpal.Workspaces.Membership{
        workspace_id: workspace.id,
        user_id: member.id,
        roles: [Enum.at(roles, rem(n, length(roles)))]
      })
    end)
  end
end

# Departments, with roles, people and a reporting line, so the departments
# screens have something to show.
if Code.ensure_loaded?(HostApp.Departments) do
  {:ok, scope} = Workspaces.load_scope(user, "a11y")

  if HostApp.Departments.list(scope, status: :all) == [] do
    alias HostApp.Departments
    alias HostApp.Departments.{Members, Reporting, Roles}

    {:ok, eng} = Departments.create(scope, %{name: "Engineering", code: "ENG"})
    {:ok, platform} = Departments.create(scope, %{name: "Platform", parent_id: eng.id})
    {:ok, support} = Departments.create(scope, %{name: "Support"})
    {:ok, lead} = Roles.create(scope, eng.id, %{name: "Project Manager", max_members: 1})
    {:ok, qa} = Roles.create(scope, eng.id, %{name: "QA", max_members: 10})
    {:ok, dev} = Roles.create(scope, platform.id, %{name: "Developer"})
    {:ok, agent} = Roles.create(scope, support.id, %{name: "Agent"})

    people = for n <- 0..7, do: Accounts.get_user_by_email("member#{n}@example.com")
    [head | rest] = people

    {:ok, _} = Members.add(scope, eng.id, head.id, lead.id)
    for person <- Enum.take(rest, 3), do: {:ok, _} = Members.add(scope, eng.id, person.id, qa.id)

    for person <- Enum.slice(rest, 3, 2),
        do: {:ok, _} = Members.add(scope, platform.id, person.id, dev.id)

    {:ok, _} = Members.add(scope, support.id, List.last(rest).id, agent.id)

    for person <- rest, do: {:ok, _} = Reporting.set_manager(scope, person.id, head.id)
    {:ok, _} = Reporting.set_manager(scope, head.id, user.id)
  end
end

IO.puts("a11y user ready: #{email}")

# Notifications, a running trial and platform admin, so those screens have
# something to show.
{:ok, _} = Dwarpal.Platform.grant(user, "platform_admin")

if Dwarpal.Notifications.unread_count(user) == 0 do
  Dwarpal.Notifications.notify(user, :announcement, %{
    title: "Welcome",
    body: "Your workspace is ready.",
    path: "/w/a11y"
  })
end

Dwarpal.Plans.start_trial(workspace, DateTime.add(DateTime.utc_now(), 30 * 86_400))

# A webhook endpoint with a delivery, so that screen has a list to check.
{:ok, scope} = Workspaces.load_scope(user, "a11y")

if Dwarpal.Webhooks.list_endpoints(scope) == [] do
  {:ok, endpoint, _secret} =
    Dwarpal.Webhooks.create_endpoint(scope, %{
      url: "https://93.184.216.34/hooks",
      events: ["invoice.sent"]
    })

  {:ok, _} = Dwarpal.Webhooks.send_test(scope, endpoint.id)
end

if Dwarpal.ApiKeys.list(scope) == [] do
  {:ok, _key, _secret} =
    Dwarpal.ApiKeys.create(scope, %{name: "Website", scopes: ["invoice:read"]})
end
