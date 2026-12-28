defmodule Dwarpal.TwoFactorPolicy do
  @moduledoc """
  Required two-factor (SE-05 to SE-11).

  A workspace may require it of every member or of chosen roles, with a grace
  period. `config :dwarpal, two_factor: [require_for_platform_roles: true]`
  requires it of anyone holding a platform role, whatever a workspace says.

  A person meets the rule with an authenticator app, a passkey, or a session
  signed in through that workspace's own SSO. Social sign-in does not count.
  Nothing is enforced while neither two-factor nor passkeys can be used, so a
  lost setting cannot lock everyone out.

  Workspace pages send a member who does not meet it to
  `two_factor: [setup_path: ...]`; you have nothing to add.
  """

  import Ecto.Query

  alias Dwarpal.{Audit, Config, Scope, Tenant, TwoFactor}
  alias Dwarpal.Accounts.{Passkey, User, UserTotp}
  alias Dwarpal.Workspaces.{Membership, Workspace}

  @everyone "*"

  @doc "True when people can set a second factor up."
  @spec available?() :: boolean()
  def available?, do: totp?() or Dwarpal.Passkeys.enabled?()

  @doc "The workspace's rule: `%{roles: :off | :all | [role], grace_days: n}`."
  @spec rule(Workspace.t()) :: %{roles: :off | :all | [String.t()], grace_days: non_neg_integer()}
  def rule(%Workspace{} = workspace) do
    roles =
      case workspace.two_factor_roles do
        [] -> :off
        [@everyone] -> :all
        roles -> roles
      end

    %{roles: roles, grace_days: workspace.two_factor_grace_days}
  end

  @doc """
  Sets the rule. Needs `settings:edit`, and the person switching it on must
  already meet it (SE-10). Options: `:roles` (`:off`, `:all` or a list) and
  `:grace_days`.
  """
  @spec set_rule(Scope.t(), keyword()) ::
          {:ok, Workspace.t()}
          | {:error, :forbidden | :unavailable | :enroll_first | Ecto.Changeset.t()}
  def set_rule(%Scope{workspace: %Workspace{} = workspace, user: user} = scope, opts) do
    roles =
      case Keyword.fetch!(opts, :roles) do
        :off -> []
        :all -> [@everyone]
        roles when is_list(roles) -> Enum.map(roles, &to_string/1)
      end

    cond do
      not Scope.permitted?(scope, "settings:edit") -> {:error, :forbidden}
      roles != [] and not available?() -> {:error, :unavailable}
      roles != [] and not met?(user, workspace) -> {:error, :enroll_first}
      true -> save(scope, roles, Keyword.get(opts, :grace_days, 0))
    end
  end

  defp save(%Scope{workspace: workspace, user: user}, roles, grace_days) do
    since = if roles != [], do: workspace.two_factor_since || DateTime.utc_now(:second)

    changeset =
      workspace
      |> Ecto.Changeset.cast(%{two_factor_grace_days: grace_days}, [:two_factor_grace_days])
      |> Ecto.Changeset.change(two_factor_roles: roles, two_factor_since: since)
      |> Ecto.Changeset.validate_number(:two_factor_grace_days,
        greater_than_or_equal_to: 0,
        less_than_or_equal_to: 90
      )

    with {:ok, updated} <- Tenant.system(fn -> repo().update(changeset) end) do
      Audit.log("workspace.two_factor_rule_changed",
        workspace: updated,
        actor: user,
        metadata: %{roles: roles, grace_days: updated.two_factor_grace_days}
      )

      {:ok, updated}
    end
  end

  @doc "True when the person has a second factor this workspace accepts."
  @spec met?(User.t(), Workspace.t() | nil) :: boolean()
  def met?(%User{} = user, workspace \\ nil) do
    (workspace != nil and user.sso_workspace_id == workspace.id and
       Dwarpal.Sso.trusts_two_factor?(workspace.id)) or
      (totp?() and TwoFactor.enabled_for?(user)) or
      (Dwarpal.Passkeys.enabled?() and Dwarpal.Passkeys.any?(user))
  end

  @doc """
  What the scope's person still has to do: `:ok`, `{:grace, deadline}` or
  `:enroll`. An operator viewing as someone else is not asked.
  """
  @spec check(Scope.t()) :: :ok | {:grace, DateTime.t()} | :enroll
  def check(%Scope{impersonator: impersonator}) when not is_nil(impersonator), do: :ok
  def check(%Scope{user: nil}), do: :ok

  def check(%Scope{} = scope) do
    case deadline(scope) do
      nil ->
        :ok

      deadline ->
        cond do
          not available?() or met?(scope.user, scope.workspace) -> :ok
          DateTime.compare(deadline, DateTime.utc_now()) == :gt -> {:grace, deadline}
          true -> :enroll
        end
    end
  end

  # When the person has to have it by, or nil when nothing asks for it.
  defp deadline(%Scope{user: user} = scope) do
    cond do
      platform_required?(user) -> DateTime.from_unix!(0)
      required_by?(scope.workspace, scope.membership) -> grace_end(scope)
      true -> nil
    end
  end

  defp grace_end(%Scope{workspace: workspace, membership: membership}) do
    from =
      Enum.max(
        [workspace.two_factor_since || DateTime.utc_now(), membership.inserted_at],
        DateTime
      )

    DateTime.add(from, workspace.two_factor_grace_days * 86_400, :second)
  end

  defp required_by?(%Workspace{two_factor_roles: [_ | _] = roles}, %Membership{} = membership),
    do: roles == [@everyone] or Enum.any?(Membership.all_roles(membership), &(&1 in roles))

  defp required_by?(_workspace, _membership), do: false

  defp platform_required?(%User{platform_roles: roles}),
    do: Config.get([:two_factor, :require_for_platform_roles]) and roles not in [nil, []]

  @doc "True when some rule asks this person for a second factor (SE-09)."
  @spec required_of?(User.t()) :: boolean()
  def required_of?(%User{} = user) do
    available?() and
      (platform_required?(user) or
         (Dwarpal.Tenancy.workspaces?(Dwarpal.Config.get(:tenancy)) and
            Enum.any?(memberships(user), &asks?/1)))
  end

  defp asks?({workspace, membership}), do: required_by?(workspace, membership)

  defp memberships(user) do
    Tenant.system(fn ->
      repo().all(
        from m in Membership,
          join: w in assoc(m, :workspace),
          where: m.user_id == ^user.id and is_nil(w.deleted_at) and is_nil(m.login_disabled_at),
          select: {w, m}
      )
    end)
  end

  @doc "Of these users, the ids that have no authenticator app or passkey (SE-11)."
  @spec unenrolled([Ecto.UUID.t()]) :: MapSet.t()
  def unenrolled(user_ids) do
    totp =
      if totp?(),
        do:
          repo().all(
            from t in UserTotp,
              where: t.user_id in ^user_ids and not is_nil(t.confirmed_at),
              select: t.user_id
          ),
        else: []

    passkeys =
      if Dwarpal.Passkeys.enabled?(),
        do: repo().all(from p in Passkey, where: p.user_id in ^user_ids, select: p.user_id),
        else: []

    MapSet.difference(MapSet.new(user_ids), MapSet.new(totp ++ passkeys))
  end

  defp totp?, do: Dwarpal.Settings.enabled?("two_factor.enabled")
  defp repo, do: Config.get(:repo)
end
