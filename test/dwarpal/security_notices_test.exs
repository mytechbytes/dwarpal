defmodule Dwarpal.SecurityNoticesTest do
  # Not async: writes runtime settings and asserts on delivered email.
  use Dwarpal.DataCase, async: false

  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, Settings}

  setup do
    user = confirmed_user_fixture()
    %{user: user, password: valid_user_password()}
  end

  describe "new-device sign-in notice" do
    test "off by default: a sign-in sends no email", %{user: user} do
      Accounts.generate_user_session_token(user, user_agent: "Mozilla/5.0 Chrome", ip: "1.2.3.4")
      refute_received {:email, _}
    end

    test "emails on a sign-in from a device not seen before", %{user: user} do
      Settings.put("email.security_notices.new_device", true)

      Accounts.generate_user_session_token(user, user_agent: "Mozilla/5.0 Chrome", ip: "1.2.3.4")

      assert_received {:email, email}
      assert email.subject == "New sign-in to your account"
      assert email.to == [{"", user.email}]
    end

    test "does not email again for the same device", %{user: user} do
      Settings.put("email.security_notices.new_device", true)

      Accounts.generate_user_session_token(user, user_agent: "Mozilla/5.0 Chrome", ip: "1.1.1.1")
      assert_received {:email, _}

      Accounts.generate_user_session_token(user, user_agent: "Mozilla/5.0 Chrome", ip: "2.2.2.2")
      refute_received {:email, _}
    end

    test "emails again for a different device", %{user: user} do
      Settings.put("email.security_notices.new_device", true)

      Accounts.generate_user_session_token(user, user_agent: "Chrome", ip: "1.1.1.1")
      assert_received {:email, _}

      Accounts.generate_user_session_token(user, user_agent: "Firefox", ip: "1.1.1.1")
      assert_received {:email, email}
      assert email.subject == "New sign-in to your account"
    end

    test "no email when the user agent is unknown", %{user: user} do
      Settings.put("email.security_notices.new_device", true)
      Accounts.generate_user_session_token(user, ip: "1.1.1.1")
      refute_received {:email, _}
    end
  end

  describe "password-changed notice" do
    @new_password "a-brand-new-password"

    test "off by default: changing the password sends no notice", %{
      user: user,
      password: password
    } do
      assert {:ok, _} = Accounts.update_user_password(user, password, %{password: @new_password})
      refute_received {:email, _}
    end

    test "emails when the password is changed", %{user: user, password: password} do
      Settings.put("email.security_notices.password_change", true)

      assert {:ok, _} = Accounts.update_user_password(user, password, %{password: @new_password})

      assert_received {:email, email}
      assert email.subject == "Your password was changed"
      assert email.to == [{"", user.email}]
    end

    test "emails when the password is reset", %{user: user} do
      Settings.put("email.security_notices.password_change", true)

      assert {:ok, _} = Accounts.reset_user_password(user, %{password: @new_password})

      assert_received {:email, email}
      assert email.subject == "Your password was changed"
    end
  end
end
