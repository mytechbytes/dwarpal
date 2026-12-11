defmodule Dwarpal.RateLimitTest do
  # Counters and config are global.
  use ExUnit.Case, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TelemetryHelpers

  alias Dwarpal.RateLimit
  alias Dwarpal.RateLimit.ETS

  setup do
    ETS.reset()
    :ok
  end

  defmodule CountingStore do
    @behaviour Dwarpal.RateLimit.Store
    @impl true
    def hit(key, window_ms, limit) do
      send(:rate_limit_test, {:hit, key, window_ms, limit})
      {:allow, 1}
    end
  end

  describe "ETS store" do
    test "allows up to the limit, then says how long to wait" do
      key = {:ets_test, make_ref()}

      assert {:allow, 1} = ETS.hit(key, 60_000, 2)
      assert {:allow, 2} = ETS.hit(key, 60_000, 2)
      assert {:deny, wait} = ETS.hit(key, 60_000, 2)
      assert wait > 0 and wait <= 60_000
    end

    test "keys are counted apart" do
      assert {:allow, 1} = ETS.hit({:a, 1}, 60_000, 1)
      assert {:allow, 1} = ETS.hit({:a, 2}, 60_000, 1)
      assert {:deny, _} = ETS.hit({:a, 1}, 60_000, 1)
    end

    test "a new window starts a new count" do
      key = {:window, make_ref()}
      assert {:allow, 1} = ETS.hit(key, 10, 1)
      assert {:deny, _} = ETS.hit(key, 10, 1)
      Process.sleep(25)
      assert {:allow, 1} = ETS.hit(key, 10, 1)
    end

    test "sweep removes counters of windows that ended" do
      ETS.hit({:sweep, 1}, 10, 5)
      Process.sleep(15)
      ETS.hit({:sweep, 2}, 60_000, 5)

      assert ETS.sweep() == 1
      assert {:allow, 2} = ETS.hit({:sweep, 2}, 60_000, 5)
    end

    test "the server sweeps on its own message" do
      ETS.hit({:auto, 1}, 5, 5)
      Process.sleep(10)
      send(Process.whereis(ETS), :sweep)
      # A call after the message is handled, since the mailbox is in order.
      :sys.get_state(ETS)
      assert {:allow, 1} = ETS.hit({:auto, 1}, 60_000, 5)
    end
  end

  describe "check/2" do
    test "counts each key apart, so one address cannot hide behind many emails" do
      put_config(rate_limits: [sign_in: {2, :minute}])

      assert :ok = RateLimit.check(:sign_in, ip: "1.1.1.1", email: "a@example.com")
      assert :ok = RateLimit.check(:sign_in, ip: "1.1.1.1", email: "b@example.com")

      # Third try from the same address, with a fresh email.
      assert {:error, {:rate_limited, seconds}} =
               RateLimit.check(:sign_in, ip: "1.1.1.1", email: "c@example.com")

      assert seconds in 1..61
    end

    test "many addresses against one email are held back too" do
      put_config(rate_limits: [sign_in: {2, :minute}])

      assert :ok = RateLimit.check(:sign_in, ip: "2.2.2.1", email: "victim@example.com")
      assert :ok = RateLimit.check(:sign_in, ip: "2.2.2.2", email: "victim@example.com")

      assert {:error, {:rate_limited, _}} =
               RateLimit.check(:sign_in, ip: "2.2.2.3", email: "victim@example.com")
    end

    test "emails are counted without regard to case or spacing" do
      put_config(rate_limits: [sign_in: {1, :minute}])

      assert :ok = RateLimit.check(:sign_in, email: "Case@Example.com")
      assert {:error, _} = RateLimit.check(:sign_in, email: "  case@example.COM ")
    end

    test "actions are counted apart" do
      put_config(rate_limits: [sign_in: {1, :minute}, magic_link: {1, :minute}])

      assert :ok = RateLimit.check(:sign_in, ip: "3.3.3.3")
      assert :ok = RateLimit.check(:magic_link, ip: "3.3.3.3")
      assert {:error, _} = RateLimit.check(:sign_in, ip: "3.3.3.3")
    end

    test "nil keys are skipped, and no keys never limits" do
      put_config(rate_limits: [sign_in: {1, :minute}])

      for _ <- 1..5, do: assert(:ok = RateLimit.check(:sign_in, ip: nil, email: nil))
      for _ <- 1..5, do: assert(:ok = RateLimit.check(:sign_in, []))
    end

    test "an action with no limit is never limited" do
      for _ <- 1..50, do: assert(:ok = RateLimit.check(:not_configured, ip: "4.4.4.4"))
      assert RateLimit.limit(:not_configured) == nil
    end

    test "defaults apply to actions left out of config, and config overrides them" do
      assert RateLimit.limit(:sign_in) == {5, :minute}
      assert RateLimit.limit(:magic_link) == {3, :minute}
      assert RateLimit.limit(:reset_password) == {3, :minute}
      assert RateLimit.limit(:invite) == {20, :hour}

      put_config(rate_limits: [sign_in: {9, :second}, export: {1, :day}])
      assert RateLimit.limit(:sign_in) == {9, :second}
      assert RateLimit.limit(:magic_link) == {3, :minute}
      assert RateLimit.limit(:export) == {1, :day}
    end

    test "units set the window" do
      put_config(rate_limits: [a: {1, :second}, b: {1, :hour}, c: {1, :day}])
      for action <- [:a, :b, :c], do: assert(:ok = RateLimit.check(action, user: 1))

      assert {:error, {:rate_limited, hour}} = RateLimit.check(:b, user: 1)
      assert {:error, {:rate_limited, day}} = RateLimit.check(:c, user: 1)
      assert hour in 1..3601
      assert day in 3600..86_401
    end

    test "the exceeded limit is reported through telemetry, without the value" do
      capture([[:rate_limit, :exceeded]])
      put_config(rate_limits: [sign_in: {1, :minute}])

      RateLimit.check(:sign_in, ip: "5.5.5.5")
      RateLimit.check(:sign_in, ip: "5.5.5.5", email: "secret@example.com")

      assert_received {:telemetry, [:rate_limit, :exceeded], %{count: 1}, metadata}
      assert metadata == %{action: :sign_in, dimension: :ip}
    end

    test "a store can be swapped in" do
      Process.register(self(), :rate_limit_test)
      put_config(rate_limit_store: CountingStore, rate_limits: [sign_in: {3, :minute}])

      assert :ok = RateLimit.check(:sign_in, ip: "6.6.6.6")
      assert_received {:hit, {:sign_in, :ip, "6.6.6.6"}, 60_000, 3}
    end
  end

  describe "config" do
    test "a limit must be {count, unit}" do
      assert {:error, _} =
               Dwarpal.Config.validate(
                 repo: Dwarpal.TestRepo,
                 rate_limits: [sign_in: {0, :minute}]
               )

      assert {:error, _} =
               Dwarpal.Config.validate(repo: Dwarpal.TestRepo, rate_limits: [sign_in: {1, :week}])

      assert {:ok, _} =
               Dwarpal.Config.validate(repo: Dwarpal.TestRepo, rate_limits: [sign_in: {1, :day}])
    end
  end
end
