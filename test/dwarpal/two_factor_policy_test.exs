defmodule Dwarpal.TwoFactorPolicyTest do
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, Reauth, Scope, TwoFactor, TwoFactorPolicy}

  setup do
    put_config(encryption_key: key(), two_factor: [enabled: true])
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "mfa-co"})
    %{owner: owner, workspace: workspace}
  end

  defp key, do: :crypto.strong_rand_bytes(32) |> Base.encode64()

  defp enroll(user) do
    %{secret: secret} = TwoFactor.begin_enrollment(user)
    code = secret |> Base.decode32!(padding: false) |> NimbleTOTP.verification_code()
    {:ok, _} = TwoFactor.confirm_enrollment(user, code)
    user
  end

  defp rule(owner, workspace, opts) do
    enroll(owner)
    {:ok, workspace} = TwoFactorPolicy.set_rule(workspace_scope(owner, workspace), opts)
    workspace
  end

  test "is off by default", %{owner: owner, workspace: workspace} do
    assert TwoFactorPolicy.rule(workspace) == %{roles: :off, grace_days: 0}
    assert TwoFactorPolicy.check(workspace_scope(owner, workspace)) == :ok
    refute TwoFactorPolicy.required_of?(owner)
  end

  test "needs the person switching it on to meet it", %{owner: owner, workspace: workspace} do
    scope = workspace_scope(owner, workspace)

    assert TwoFactorPolicy.set_rule(scope, roles: :all) == {:error, :enroll_first}
    enroll(owner)
    assert {:ok, workspace} = TwoFactorPolicy.set_rule(scope, roles: :all)
    assert TwoFactorPolicy.rule(workspace).roles == :all

    assert TwoFactorPolicy.set_rule(%{scope | permissions: MapSet.new()}, roles: :off) ==
             {:error, :forbidden}
  end

  test "cannot be switched on while there is no way to meet it", ctx do
    put_config(encryption_key: nil)

    assert TwoFactorPolicy.set_rule(workspace_scope(ctx.owner, ctx.workspace), roles: :all) ==
             {:error, :unavailable}
  end

  test "asks only the chosen roles, after the grace period", ctx do
    workspace = rule(ctx.owner, ctx.workspace, roles: [:owner], grace_days: 3)
    other = confirmed_user_fixture()
    enroll(other)

    scope = workspace_scope(ctx.owner, workspace)
    TwoFactor.disable(ctx.owner, force: true)

    assert {:grace, deadline} = TwoFactorPolicy.check(scope)
    assert DateTime.diff(deadline, DateTime.utc_now(), :day) in 2..3

    past = %{scope | workspace: %{scope.workspace | two_factor_grace_days: 0}}
    assert TwoFactorPolicy.check(past) == :enroll

    member = %{past | membership: %{past.membership | roles: ["member"]}}
    assert TwoFactorPolicy.check(member) == :ok

    assert TwoFactorPolicy.check(%{past | impersonator: other}) == :ok

    assert TwoFactorPolicy.check(%{past | user: %{ctx.owner | sso_workspace_id: workspace.id}}) ==
             :ok
  end

  test "cannot be switched off by someone it is required of", ctx do
    rule(ctx.owner, ctx.workspace, roles: :all)

    assert TwoFactor.disable(ctx.owner) == {:error, :required}
    assert TwoFactor.disable(ctx.owner, force: true) == :ok
  end

  test "lists who has not enrolled", %{owner: owner} do
    other = enroll(confirmed_user_fixture())

    assert TwoFactorPolicy.unenrolled([owner.id, other.id]) == MapSet.new([owner.id])
  end

  test "can be required of every platform role" do
    {:ok, admin} = Dwarpal.Platform.grant(confirmed_user_fixture(), "platform_admin")
    scope = Scope.for_user(admin)
    assert TwoFactorPolicy.check(scope) == :ok

    put_config(two_factor: [enabled: true, require_for_platform_roles: true])

    assert TwoFactorPolicy.check(scope) == :enroll
  end

  describe "re-authentication" do
    defp signed_in(user) do
      token = Accounts.generate_user_session_token(user)
      Accounts.get_user_by_session_token(token)
    end

    defp age(user) do
      TestRepo.query!(
        "UPDATE dwarpal_user_tokens SET authenticated_at = now() - interval '1 hour'"
      )

      Reauth.refresh(user)
    end

    test "a new session is recent, an old one is not, and a password renews it", %{owner: owner} do
      user = signed_in(owner)
      assert Reauth.recent?(user)

      user = age(user)
      refute Reauth.recent?(user)
      assert :password in Reauth.methods(user)

      assert Reauth.confirm(user, {:password, "wrong password here"}) == {:error, :invalid}
      assert Accounts.get_user(user.id).failed_attempts == 1
      assert Reauth.confirm(user, {:password, valid_user_password()}) == :ok
      assert Reauth.recent?(Reauth.refresh(user))
      assert Accounts.get_user(user.id).failed_attempts == 0
    end

    test "repeated failures lock the account", %{owner: owner} do
      user = signed_in(owner)

      for _ <- 1..Dwarpal.Settings.get("lockout.max_attempts"),
          do: Reauth.confirm(user, {:password, "no"})

      assert Reauth.confirm(user, {:password, valid_user_password()}) == {:error, :locked}
    end

    test "a link works once, for its owner only", %{owner: owner} do
      put_config(sign_in: [password: [enabled: false]])
      user = owner |> signed_in() |> age()
      assert Reauth.methods(user) == [:email]

      me = self()

      Reauth.deliver_link(user, fn token ->
        send(me, {:token, token})
        "http://x/#{token}"
      end)

      assert_receive {:token, token}

      assert Reauth.confirm_link(signed_in(confirmed_user_fixture()), token) == {:error, :invalid}
      assert Reauth.confirm_link(user, token) == :ok
      assert Reauth.confirm_link(user, token) == {:error, :invalid}
    end

    test "only local paths are returned to" do
      assert Reauth.return_to(%{"return_to" => "/users/settings"}) == "/users/settings"

      for bad <- ["https://evil.example", "//evil.example", "/\\evil.example", nil] do
        assert Reauth.return_to(%{"return_to" => bad}) ==
                 Dwarpal.Config.get([:auth, :signed_in_path])
      end
    end
  end
end
