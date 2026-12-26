defmodule HostAppWeb.WorkspaceLive.TwoFactorRuleTest do
  use HostAppWeb.ConnCase, async: false

  alias Dwarpal.{TestHelpers, TwoFactor}

  setup %{conn: conn} do
    owner = TestHelpers.confirmed_user_fixture()
    workspace = TestHelpers.workspace_fixture(owner, %{slug: "rule-host"})
    member = TestHelpers.confirmed_user_fixture()
    TestHelpers.membership_fixture(workspace, member, ["member"])
    %{conn: conn, owner: owner, member: member}
  end

  defp enroll(user) do
    %{secret: secret} = TwoFactor.begin_enrollment(user)
    code = secret |> Base.decode32!(padding: false) |> NimbleTOTP.verification_code()
    {:ok, _} = TwoFactor.confirm_enrollment(user, code)
  end

  test "an owner requires it, and a member without it is sent to set it up", ctx do
    owner_conn = log_in_user(ctx.conn, ctx.owner)
    {:ok, lv, _} = live(owner_conn, ~p"/w/rule-host/settings")

    lv |> form("#two_factor_rule_form", %{who: "all"}) |> render_submit()
    assert render(lv) =~ "on your own account first"

    enroll(ctx.owner)
    lv |> form("#two_factor_rule_form", %{who: "all"}) |> render_submit()
    assert render(lv) =~ "Settings saved."

    {:ok, members, _} = live(owner_conn, ~p"/w/rule-host/members")
    assert has_element?(members, "#no_two_factor_#{ctx.member.id}")
    refute has_element?(members, "#no_two_factor_#{ctx.owner.id}")

    member_conn = log_in_user(build_conn(), ctx.member)

    assert member_conn |> get(~p"/w/rule-host") |> redirected_to() ==
             "/users/settings/two-factor"

    enroll(ctx.member)
    assert {:ok, _, _} = live(member_conn, ~p"/w/rule-host")
  end
end
