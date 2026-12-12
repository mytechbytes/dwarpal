defmodule Dwarpal.AccountsSecurityTest do
  # Rate limits, lockout and the audit log use global config and counters.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TelemetryHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, Audit, Settings}
  alias Dwarpal.Accounts.User
  alias Dwarpal.Audit.Event
  alias Dwarpal.RateLimit.ETS

  setup do
    ETS.reset()
    put_config(lockout: [max_attempts: 3, duration_minutes: 15])
    user = confirmed_user_fixture()
    %{user: user, password: valid_user_password()}
  end

  defp events(action),
    do: TestRepo.all(from e in Event, where: e.action == ^action, order_by: e.inserted_at)

  defp wrong(user, ip \\ "9.9.9.9"),
    do: Accounts.authenticate(user.email, "wrong-password-here", ip: ip)

  describe "authenticate/3" do
    test "returns the user for the right password", %{user: user, password: password} do
      assert {:ok, found} = Accounts.authenticate(user.email, password, ip: "1.2.3.4")
      assert found.id == user.id
    end

    test "matches the email without regard to case", %{user: user, password: password} do
      assert {:ok, _} = Accounts.authenticate(String.upcase(user.email), password)
    end

    test "a wrong password and an unknown email look the same", %{user: user} do
      assert {:error, :invalid_credentials} = wrong(user)

      assert {:error, :invalid_credentials} =
               Accounts.authenticate("nobody@example.com", "whatever-password", ip: "9.9.9.8")
    end

    test "fails when password sign-in is off", %{user: user, password: password} do
      put_config(sign_in: [password: [enabled: false]])
      assert {:error, :invalid_credentials} = Accounts.authenticate(user.email, password)
    end

    test "an account with no password just fails", %{} do
      {:ok, user} =
        Accounts.register_user(%{email: unique_user_email(), password: valid_user_password()})

      TestRepo.update_all(from(u in User, where: u.id == ^user.id), set: [hashed_password: nil])

      assert {:error, :invalid_credentials} = Accounts.authenticate(user.email, "anything-at-all")
    end
  end

  describe "lockout" do
    test "locks password sign-in after too many failures, and emails the user", %{
      user: user,
      password: password
    } do
      assert {:error, :invalid_credentials} = wrong(user)
      assert {:error, :invalid_credentials} = wrong(user)
      refute_received {:email, _}
      assert {:error, :invalid_credentials} = wrong(user)

      assert_received {:email, email}
      assert email.to == [{"", user.email}]
      assert email.subject == "Password sign-in paused"
      assert email.text_body =~ "15 minutes"

      locked = Accounts.get_user!(user.id)
      assert Accounts.locked?(locked)
      assert locked.failed_attempts == 0

      # Even the right password is refused while locked.
      assert {:error, :locked} = Accounts.authenticate(user.email, password, ip: "9.9.9.9")
      assert {:error, :locked} = wrong(user)
      refute_received {:email, _}
    end

    test "failures on other accounts do not count", %{user: user} do
      other = confirmed_user_fixture()
      wrong(other)
      wrong(other)
      assert {:error, :invalid_credentials} = wrong(user)
      refute Accounts.locked?(Accounts.get_user!(user.id))
    end

    test "a good sign-in clears the count", %{user: user, password: password} do
      wrong(user)
      wrong(user)
      assert Accounts.get_user!(user.id).failed_attempts == 2

      assert {:ok, _} = Accounts.authenticate(user.email, password, ip: "9.9.9.7")
      assert Accounts.get_user!(user.id).failed_attempts == 0

      # So two more failures do not lock.
      wrong(user)
      wrong(user)
      refute Accounts.locked?(Accounts.get_user!(user.id))
    end

    test "the lock ends by itself", %{user: user, password: password} do
      for _ <- 1..3, do: wrong(user)
      assert {:error, :locked} = Accounts.authenticate(user.email, password)

      TestRepo.update_all(from(u in User, where: u.id == ^user.id),
        set: [locked_until: DateTime.add(DateTime.utc_now(:second), -1)]
      )

      refute Accounts.locked?(Accounts.get_user!(user.id))
      assert {:ok, _} = Accounts.authenticate(user.email, password)
      assert Accounts.get_user!(user.id).locked_until == nil
    end

    test "uses the configured number of attempts and duration", %{user: user} do
      put_config(lockout: [max_attempts: 1, duration_minutes: 60])
      wrong(user)

      locked = Accounts.get_user!(user.id)
      assert DateTime.diff(locked.locked_until, DateTime.utc_now()) in 3590..3601
      assert_received {:email, %{text_body: body}}
      assert body =~ "60 minutes"
    end

    test "a runtime override of the thresholds takes effect over config", %{user: user} do
      # Config (from setup) allows 3 attempts for 15 minutes; override both.
      assert {:ok, 1} = Settings.put("lockout.max_attempts", 1)
      assert {:ok, 60} = Settings.put("lockout.duration_minutes", 60)

      wrong(user)

      locked = Accounts.get_user!(user.id)
      assert Accounts.locked?(locked)
      assert DateTime.diff(locked.locked_until, DateTime.utc_now()) in 3590..3601
      assert_received {:email, %{text_body: body}}
      assert body =~ "60 minutes"
    end

    test "a password reset lifts the lock", %{user: user, password: password} do
      for _ <- 1..3, do: wrong(user)
      assert {:error, :locked} = Accounts.authenticate(user.email, password)

      {:ok, _} =
        Accounts.reset_user_password(Accounts.get_user!(user.id), %{
          password: "a-brand-new-password"
        })

      assert {:ok, _} = Accounts.authenticate(user.email, "a-brand-new-password", ip: "9.9.9.6")
    end

    test "magic link sign-in still works while locked", %{user: user} do
      for _ <- 1..3, do: wrong(user)
      assert :ok = Accounts.request_login_link(user.email, & &1, ip: "9.9.9.5")
      assert_received {:email, %{subject: "Your sign-in link"}}
    end

    test "reports the lock through telemetry and the audit log", %{user: user} do
      capture([[:account, :locked]])
      for _ <- 1..3, do: wrong(user)

      assert_received {:telemetry, [:account, :locked], %{count: 1},
                       %{user_id: id, ip: "9.9.9.9"}}

      assert id == user.id

      assert [%{actor_id: ^id, ip: "9.9.9.9", metadata: %{"minutes" => 15}}] =
               events("user.locked")
    end
  end

  describe "rate limiting" do
    test "stops sign-in attempts from one address", %{user: user} do
      put_config(rate_limits: [sign_in: {2, :minute}], lockout: [max_attempts: 50])
      capture([[:sign_in, :failure]])

      assert {:error, :invalid_credentials} = wrong(user, "7.7.7.7")

      assert {:error, :invalid_credentials} =
               Accounts.authenticate("other@example.com", "x-password-1", ip: "7.7.7.7")

      assert {:error, {:rate_limited, seconds}} =
               Accounts.authenticate("third@example.com", "x-password-2", ip: "7.7.7.7")

      assert seconds in 1..61

      # The right password is held back as well.
      assert {:error, {:rate_limited, _}} =
               Accounts.authenticate(user.email, valid_user_password(), ip: "7.7.7.7")

      assert_received {:telemetry, [:sign_in, :failure], _,
                       %{reason: :rate_limited, user_id: nil}}
    end

    test "stops attempts on one email from many addresses", %{user: user} do
      put_config(rate_limits: [sign_in: {2, :minute}], lockout: [max_attempts: 50])

      wrong(user, "8.0.0.1")
      wrong(user, "8.0.0.2")
      assert {:error, {:rate_limited, _}} = wrong(user, "8.0.0.3")
    end

    test "rate-limited attempts are not written to the audit log", %{user: user} do
      put_config(rate_limits: [sign_in: {1, :minute}], lockout: [max_attempts: 50])
      wrong(user, "8.1.0.1")
      wrong(user, "8.1.0.1")
      wrong(user, "8.1.0.1")

      assert length(events("user.sign_in_failed")) == 1
    end

    test "request_login_link/3 sends mail only for real accounts, and says :ok either way", %{
      user: user
    } do
      assert :ok = Accounts.request_login_link(user.email, &"http://x/#{&1}", ip: "1.0.0.1")
      assert_received {:email, %{subject: "Your sign-in link"}}

      assert :ok =
               Accounts.request_login_link("nobody@example.com", &"http://x/#{&1}", ip: "1.0.0.1")

      refute_received {:email, _}
    end

    test "request_login_link/3 is limited per address and per email", %{user: user} do
      put_config(rate_limits: [magic_link: {2, :minute}])

      assert :ok = Accounts.request_login_link(user.email, & &1, ip: "1.0.1.1")
      assert :ok = Accounts.request_login_link(user.email, & &1, ip: "1.0.1.2")

      assert {:error, {:rate_limited, _}} =
               Accounts.request_login_link(user.email, & &1, ip: "1.0.1.3")
    end

    test "request_password_reset/3 sends the reset link and is limited", %{user: user} do
      put_config(rate_limits: [reset_password: {1, :minute}])

      assert :ok = Accounts.request_password_reset(user.email, &"http://x/#{&1}", ip: "1.0.2.1")
      assert_received {:email, %{subject: "Reset your password"}}

      assert {:error, {:rate_limited, _}} =
               Accounts.request_password_reset(user.email, & &1, ip: "1.0.2.1")

      refute_received {:email, _}
    end

    test "request_password_reset/3 says :ok for an unknown email" do
      assert :ok = Accounts.request_password_reset("nobody@example.com", & &1, ip: "1.0.3.1")
      refute_received {:email, _}
    end
  end

  describe "audit and telemetry of sign-in" do
    test "a failure is recorded with the account and address, and no password", %{user: user} do
      capture([[:sign_in, :failure]])
      wrong(user, "5.4.3.2")

      assert [event] = events("user.sign_in_failed")
      assert event.actor_id == user.id
      assert event.ip == "5.4.3.2"
      assert event.workspace_id == nil
      assert event.metadata == %{"reason" => "invalid_credentials"}
      refute inspect(event) =~ "wrong-password-here"

      assert_received {:telemetry, [:sign_in, :failure], %{count: 1},
                       %{reason: :invalid_credentials, user_id: id, ip: "5.4.3.2"}}

      assert id == user.id
    end

    test "an unknown address is kept, but only when it looks like an email" do
      Accounts.authenticate("ghost@example.com", "x-password-1", ip: "5.4.3.1")
      Accounts.authenticate("my secret password", "x-password-2", ip: "5.4.3.1")

      assert [a, b] = events("user.sign_in_failed")
      assert Enum.map([a, b], & &1.metadata["email"]) |> Enum.sort() == [nil, "ghost@example.com"]
      assert Enum.all?([a, b], &(&1.actor_id == nil))
    end

    test "a locked attempt is recorded as locked", %{user: user} do
      for _ <- 1..3, do: wrong(user)
      Accounts.authenticate(user.email, valid_user_password(), ip: "5.4.3.0")

      assert Enum.any?(events("user.sign_in_failed"), &(&1.metadata["reason"] == "locked"))
    end

    test "password changes and resets are recorded", %{user: user, password: password} do
      {:ok, _} =
        Accounts.update_user_password(user, password, %{password: "another-long-password"})

      {:ok, _} =
        Accounts.reset_user_password(Accounts.get_user!(user.id), %{
          password: "yet-another-password"
        })

      assert [%{actor_id: id}] = events("user.password_changed")
      assert id == user.id
      assert [%{actor_id: ^id}] = events("user.password_reset")
    end

    test "a failed password change is not recorded", %{user: user} do
      {:error, _} =
        Accounts.update_user_password(user, "not-my-password", %{
          password: "another-long-password"
        })

      assert events("user.password_changed") == []
    end

    test "an email change is recorded", %{user: user} do
      new_email = unique_user_email()

      {:ok, _} =
        Accounts.request_user_email_change(
          user,
          valid_user_password(),
          %{email: new_email},
          &"http://x/#{&1}"
        )

      assert events("user.email_changed") == []

      assert_received {:email, %{text_body: body, to: [{"", ^new_email}]}}
      [_, token] = Regex.run(~r{http://x/(\S+)}, body)
      assert {:ok, _} = Accounts.update_user_email(user, token)

      assert [%{actor_id: id}] = events("user.email_changed")
      assert id == user.id
    end
  end

  describe "audit config" do
    test "can be turned off", %{user: user} do
      put_config(audit: [enabled: false])
      wrong(user)
      assert Audit.log("custom.thing") == :ok
      assert TestRepo.aggregate(Event, :count) == 0
    end

    test "can keep events without the address", %{user: user} do
      put_config(audit: [store_ip: false])
      wrong(user, "5.5.5.5")
      assert [%{ip: nil}] = events("user.sign_in_failed")
    end
  end
end
