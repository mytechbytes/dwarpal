defmodule Dwarpal.AccountsConfigTest do
  # Changes the global config, so it cannot run alongside other tests.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.Accounts
  alias Dwarpal.Accounts.UserNotifier

  describe "password sign-in disabled" do
    setup do
      put_config(sign_in: [password: [enabled: false]])
      :ok
    end

    test "registering needs no password" do
      assert {:ok, user} = Accounts.register_user(%{email: unique_user_email()})
      assert is_nil(user.hashed_password)
    end

    test "a supplied password is ignored" do
      assert {:ok, user} = Accounts.register_user(valid_user_attributes())
      assert is_nil(user.hashed_password)
    end

    test "signing in with a password finds nobody" do
      {:ok, user} = Accounts.register_user(%{email: unique_user_email()})
      refute Accounts.get_user_by_email_and_password(user.email, valid_user_password())
    end
  end

  test "a longer minimum password length is enforced" do
    put_config(sign_in: [password: [min_length: 20]])

    assert {:error, changeset} =
             Accounts.register_user(valid_user_attributes(password: "only 16 chars!!!"))

    assert "should be at least 20 character(s)" in errors_on(changeset).password
  end

  test "profile defaults come from config" do
    put_config(
      profile: [
        locales: ["en-IN", "hi-IN"],
        default_locale: "hi-IN",
        default_time_zone: "Asia/Kolkata"
      ]
    )

    {:ok, user} = Accounts.register_user(valid_user_attributes())
    assert {user.locale, user.time_zone} == {"hi-IN", "Asia/Kolkata"}
  end

  test "an explicit locale at registration is kept" do
    {:ok, user} = Accounts.register_user(valid_user_attributes(locale: "hi-IN"))
    assert user.locale == "hi-IN"
  end

  test "session lifetime comes from config" do
    put_config(session: [ttl_days: 1])
    user = user_fixture()
    token = Accounts.generate_user_session_token(user)

    Dwarpal.TestRepo.update_all(Dwarpal.Accounts.UserToken,
      set: [inserted_at: DateTime.add(DateTime.utc_now(:second), -2, :day)]
    )

    refute Accounts.get_user_by_session_token(token)
  end

  describe "UserNotifier" do
    test "raises a clear error when no mailer is configured" do
      put_config(mailer: nil)
      user = user_fixture()

      error =
        assert_raise ArgumentError, fn ->
          UserNotifier.deliver_confirmation_instructions(user, "http://x/token")
        end

      assert error.message =~ ":mailer is not set"
    end

    test "returns the mailer's error when delivery fails" do
      user = user_fixture()
      Swoosh.Adapters.Test.fail_next_delivery(:smtp_down)

      assert {:error, :smtp_down} =
               UserNotifier.deliver_magic_link_instructions(user, "http://x/t")
    end

    test "greets by name when there is one, otherwise by email" do
      {:ok, named} = Accounts.register_user(valid_user_attributes(name: "Asha"))
      {:ok, email} = UserNotifier.deliver_reset_password_instructions(named, "http://x/t")
      assert email.text_body =~ "Hi Asha,"

      plain = user_fixture()
      {:ok, email} = UserNotifier.deliver_reset_password_instructions(plain, "http://x/t")
      assert email.text_body =~ "Hi #{plain.email},"
    end
  end
end
