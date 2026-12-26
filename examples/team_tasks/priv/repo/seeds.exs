# A demo account to sign in with while developing: demo@example.com, with the
# password below. Never create it in production.
alias Dwarpal.Accounts

email = "demo@example.com"

if Mix.env() == :dev and is_nil(Accounts.get_user_by_email(email)) do
  {:ok, user} =
    Accounts.register_user(%{email: email, password: "a-demo-password-only"})

  {:ok, user} = user |> Accounts.User.confirm_changeset() |> Dwarpal.Config.get(:repo).update()

  {:ok, _} = Dwarpal.Workspaces.create_workspace(user, %{name: "Acme", slug: "acme"})
end
