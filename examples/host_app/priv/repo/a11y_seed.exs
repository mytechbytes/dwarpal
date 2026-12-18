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

IO.puts("a11y user ready: #{email}")
