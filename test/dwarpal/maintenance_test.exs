defmodule Dwarpal.MaintenanceTest do
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers
  import ExUnit.CaptureLog

  alias Dwarpal.{Accounts, ApiTokens, Audit, Maintenance, ServiceTokens}
  alias Dwarpal.Accounts.{ApiToken, User, UserToken}
  alias Dwarpal.Audit.Event

  @key "2qbKhVXjxYdZCvNfJHa3A2b/u7AqomTXX8lRD/PsxIk="

  setup do
    put_config(token_signing_secret: @key)
    %{user: confirmed_user_fixture()}
  end

  defp past(days),
    do: DateTime.utc_now(:second) |> DateTime.add(-days * 86_400, :second)

  test "purges an account past its grace period", %{user: user} do
    user |> Ecto.Changeset.change(deletion_scheduled_at: past(1)) |> TestRepo.update!()

    assert %{accounts: {:ok, %{purged: 1, failed: 0}}} = Maintenance.run()
    refute TestRepo.get(User, user.id)
  end

  test "deletes expired tokens and sessions, and keeps live ones", %{user: user} do
    ApiTokens.issue_pair(user)
    {:ok, {old, _}} = ApiTokens.create_personal_token(user)
    old |> Ecto.Changeset.change(expires_at: past(1)) |> TestRepo.update!()
    {:ok, _} = ServiceTokens.create_token("forever")

    live = Accounts.generate_user_session_token(user)
    Accounts.generate_user_session_token(user)

    TestRepo.update_all(
      from(t in UserToken, where: t.token != ^UserToken.hash(live)),
      set: [inserted_at: past(400)]
    )

    result = Maintenance.run()

    assert result.api_tokens == {:ok, 1}
    assert result.service_tokens == {:ok, 0}
    assert {:ok, deleted} = result.sessions
    assert deleted >= 1
    assert TestRepo.aggregate(ApiToken, :count) == 1
    assert Accounts.get_user_by_session_token(live)
  end

  test "keeps audit events until a retention is set", %{user: user} do
    Audit.log("user.password_changed", actor: user)
    TestRepo.update_all(Event, set: [inserted_at: past(100)])

    refute Map.has_key?(Maintenance.run(), :audit_log)
    assert TestRepo.aggregate(Event, :count) > 0

    put_config(maintenance: [audit_retention_days: 30])
    assert {:ok, count} = Maintenance.run().audit_log
    assert count > 0
  end

  test "a failing step is logged and the others still run", %{user: user} do
    user |> Ecto.Changeset.change(deletion_scheduled_at: past(1)) |> TestRepo.update!()
    # A retention no database can subtract from a date.
    put_config(maintenance: [audit_retention_days: 100_000_000_000])

    {result, log} = with_log(fn -> Maintenance.run() end)

    assert {:error, message} = result.audit_log
    assert is_binary(message)
    assert log =~ "audit_log failed"
    assert {:ok, %{purged: 1}} = result.accounts
    assert {:ok, _} = result.sessions
  end

  test "skips workspace steps in an app without workspaces" do
    put_config(tenancy: :none)

    result = Maintenance.run()
    refute Map.has_key?(result, :workspaces)
    refute Map.has_key?(result, :files)
  end

  test "the worker runs it" do
    assert Maintenance.Worker.perform(%Oban.Job{}) == :ok
  end

  describe "the scheduler (JB-04)" do
    test "runs under the lock" do
      assert {:ok, %{accounts: {:ok, _}}} = Maintenance.Scheduler.run_locked()
    end

    test "runs on its timer", %{user: user} do
      user |> Ecto.Changeset.change(deletion_scheduled_at: past(1)) |> TestRepo.update!()

      pid = start_supervised!({Maintenance.Scheduler, initial_delay: 0, name: :scheduler_test})

      assert eventually(fn ->
               # Answered only between runs, so a run is never cut off.
               :sys.get_state(pid)
               is_nil(TestRepo.get(User, user.id))
             end)
    end

    defp eventually(fun, tries \\ 100) do
      fun.() || (tries > 0 && Process.sleep(10) == :ok && eventually(fun, tries - 1))
    end
  end
end
