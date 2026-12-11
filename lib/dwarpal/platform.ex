defmodule Dwarpal.Platform do
  @moduledoc """
  Platform roles (RP-06): `platform_admin`, `support` and any others in
  `config :dwarpal, :platform_roles`. They are for the people who run the
  product, are stored on the user, and are kept apart from workspace roles.

  A platform role does not let anyone into a workspace. Its permissions are
  checked with `Dwarpal.platform_can?/2`.

  There is no screen for this. Grant a role from a console or a release task:

      user = Dwarpal.Accounts.get_user_by_email("you@example.com")
      {:ok, _} = Dwarpal.Platform.grant(user, "platform_admin")
  """

  alias Dwarpal.Accounts.User
  alias Dwarpal.Permissions

  defp repo, do: Dwarpal.Config.get(:repo)

  @doc "Gives the user a platform role. Granting it twice changes nothing."
  @spec grant(User.t(), String.t()) :: {:ok, User.t()} | {:error, :unknown_role}
  def grant(%User{} = user, role) when is_binary(role) do
    change(user, role, fn roles -> Enum.uniq(roles ++ [role]) end)
  end

  @doc "Takes a platform role away. Revoking one the user lacks changes nothing."
  @spec revoke(User.t(), String.t()) :: {:ok, User.t()} | {:error, :unknown_role}
  def revoke(%User{} = user, role) when is_binary(role) do
    change(user, role, fn roles -> List.delete(roles, role) end)
  end

  @doc "The user's platform permissions."
  @spec permissions(User.t()) :: Permissions.t()
  def permissions(%User{platform_roles: roles}), do: Permissions.for_platform_roles(roles)

  defp change(user, role, fun) do
    if role in Permissions.platform_role_names() do
      # Read the roles again, so two changes at once do not lose one.
      fresh = repo().get!(User, user.id)

      fresh
      |> Ecto.Changeset.change(platform_roles: fun.(fresh.platform_roles))
      |> repo().update()
    else
      {:error, :unknown_role}
    end
  end
end
