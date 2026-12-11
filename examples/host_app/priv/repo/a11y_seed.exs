# A confirmed user with a workspace, for the accessibility check
# (scripts/a11y). Safe to run again.
#
#     mix run priv/repo/a11y_seed.exs

alias Dwarpal.{Accounts, Workspaces}

email = "a11y@example.com"
password = "a-long-valid-password"

user =
  case Accounts.get_user_by_email(email) do
    nil ->
      {:ok, user} = Accounts.register_user(%{email: email, password: password, name: "Access Check"})
      {:ok, user} = user |> Accounts.User.confirm_changeset() |> HostApp.Repo.update()
      user

    user ->
      user
  end

unless Workspaces.get_workspace_by_slug("a11y") do
  {:ok, _workspace} = Workspaces.create_workspace(user, %{name: "Access Check", slug: "a11y"})
end

IO.puts("a11y user ready: #{email}")
