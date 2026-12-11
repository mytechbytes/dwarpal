defmodule Dwarpal.AsyncMailTest do
  # Changes the global config.
  use Dwarpal.DataCase, async: false

  import ExUnit.CaptureLog
  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.Accounts

  defp url(token), do: "https://app.test/t/#{token}"

  defp sent(timeout \\ 0) do
    receive do
      {:email, email} -> email
    after
      timeout -> nil
    end
  end

  describe "request_login_link/3" do
    test "sends in the request by default" do
      user = user_fixture()

      assert :ok = Accounts.request_login_link(user.email, &url/1, ip: "7.7.0.1")
      assert %{subject: "Your sign-in link"} = sent()
    end

    test "with async: true answers :ok and the mail goes out in the background" do
      user = user_fixture()

      assert :ok = Accounts.request_login_link(user.email, &url/1, ip: "7.7.0.2", async: true)
      assert :ok = Accounts.await_deliveries()
      assert %{subject: "Your sign-in link"} = sent(500)
    end

    test "an unknown address sends nothing either way" do
      assert :ok =
               Accounts.request_login_link("nobody@example.com", &url/1,
                 ip: "7.7.0.3",
                 async: true
               )

      assert :ok = Accounts.await_deliveries()
      assert sent(50) == nil
    end

    test "the config turns it on for every call, and a call can turn it off" do
      put_config(email: [async: true])
      user = user_fixture()

      assert :ok = Accounts.request_login_link(user.email, &url/1, ip: "7.7.0.4")
      assert :ok = Accounts.await_deliveries()
      assert %{} = sent(500)

      assert :ok = Accounts.request_login_link(user.email, &url/1, ip: "7.7.0.4", async: false)
      assert %{} = sent()
    end

    test "a failed send is logged, not raised" do
      put_config(mailer: Dwarpal.FailingMailer)
      user = user_fixture()

      log =
        capture_log(fn ->
          assert :ok =
                   Accounts.request_login_link(user.email, &url/1, ip: "7.7.0.5", async: true)

          assert :ok = Accounts.await_deliveries()
        end)

      assert log =~ "could not send an email"
      assert log =~ "mailer_down"
    end
  end

  describe "request_password_reset/3" do
    test "with async: true the reset mail goes out in the background" do
      user = user_fixture()

      assert :ok = Accounts.request_password_reset(user.email, &url/1, ip: "7.7.1.1", async: true)
      assert :ok = Accounts.await_deliveries()
      assert %{subject: "Reset your password"} = sent(500)
    end
  end

  describe "sign_up/3" do
    test "with async: true the verification mail goes out in the background" do
      attrs = valid_user_attributes()

      assert {:ok, email} = Accounts.sign_up(attrs, &url/1, async: true)
      assert email == attrs.email
      assert :ok = Accounts.await_deliveries()
      assert %{subject: "Confirm your email address"} = sent(500)
    end

    test "quiet mode with async: true sends a sign-in link to an existing account" do
      put_config(sign_in: [registration: [quiet: true]])
      user = confirmed_user_fixture()

      assert {:ok, _} =
               Accounts.sign_up(valid_user_attributes(%{email: user.email}), &url/1,
                 login_url_fun: &url/1,
                 async: true
               )

      assert :ok = Accounts.await_deliveries()
      assert %{subject: "Your sign-in link"} = sent(500)
    end
  end

  test "await_deliveries/1 is :ok at once when nothing is sending" do
    assert :ok = Accounts.await_deliveries(10)
  end
end
