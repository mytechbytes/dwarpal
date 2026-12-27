defmodule Dwarpal.AdminDisconnectTest do
  use Dwarpal.DataCase, async: true

  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, Admin, Auth, Scope}

  setup do
    {:ok, admin} = Dwarpal.Platform.grant(confirmed_user_fixture(), "platform_admin")
    user = confirmed_user_fixture()
    token = Accounts.generate_user_session_token(user)
    topic = Auth.live_socket_id(token)

    %{scope: Scope.for_user(admin), user: user, topic: topic}
  end

  test "suspending closes the person's open pages", %{scope: scope, user: user, topic: topic} do
    assert {:ok, %{suspended_at: %DateTime{}}} = Admin.suspend_user(scope, user.id)
    assert_received {:broadcast, ^topic, "disconnect", %{}}
  end

  test "resetting sign-in does too", %{scope: scope, user: user, topic: topic} do
    assert {:ok, _} = Admin.reset_sign_in(scope, user.id)
    assert_received {:broadcast, ^topic, "disconnect", %{}}
  end
end
