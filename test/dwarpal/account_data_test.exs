defmodule Dwarpal.FailingDeleteCallbacks do
  @moduledoc false
  @behaviour Dwarpal.Callbacks

  @impl true
  def delete_user_data(_user), do: {:error, :host_said_no}
end

defmodule Dwarpal.RaisingDeleteCallbacks do
  @moduledoc false
  @behaviour Dwarpal.Callbacks

  @impl true
  def delete_user_data(_user), do: raise("boom")
end

defmodule Dwarpal.AccountDataTest do
  use Dwarpal.DataCase, async: false

  import Dwarpal.TestHelpers
  import Dwarpal.ConfigHelpers

  alias Dwarpal.Accounts
  alias Dwarpal.Accounts.User

  defp repo, do: Dwarpal.Config.get(:repo)

  defp backdate(user) do
    past = DateTime.utc_now() |> DateTime.add(-1, :day) |> DateTime.truncate(:second)

    {1, _} =
      repo().update_all(from(u in User, where: u.id == ^user.id),
        set: [deletion_scheduled_at: past]
      )

    :ok
  end

  describe "export_user_data/1" do
    test "returns the account, identities and sessions" do
      user = confirmed_user_fixture()
      Accounts.generate_user_session_token(user)

      data = Accounts.export_user_data(user)

      assert data["account"]["id"] == user.id
      assert data["account"]["email"] == user.email
      assert is_list(data["identities"])
      assert length(data["sessions"]) == 1
    end

    test "merges the host callback's data under \"app\"" do
      put_config(callbacks: Dwarpal.TestCallbacks)
      user = confirmed_user_fixture()

      assert Accounts.export_user_data(user)["app"] == %{"host_id" => user.id}
    end

    test "uses an empty map when no callback is set" do
      user = confirmed_user_fixture()
      assert Accounts.export_user_data(user)["app"] == %{}
    end
  end

  describe "request_account_deletion/1 and cancel_account_deletion/1" do
    test "schedules deletion within the grace window and signs the user out" do
      user = confirmed_user_fixture()
      Accounts.generate_user_session_token(user)

      {:ok, user, tokens} = Accounts.request_account_deletion(user)

      assert Accounts.deletion_scheduled?(user)
      assert length(tokens) == 1
      assert Accounts.list_user_sessions(user) == []

      days = Dwarpal.Settings.get("account.deletion_grace_days")
      expected = DateTime.add(DateTime.utc_now(), days * 24 * 60 * 60, :second)
      assert DateTime.diff(expected, user.deletion_scheduled_at) |> abs() < 120
    end

    test "cancelling clears the schedule" do
      user = confirmed_user_fixture()
      {:ok, user, _} = Accounts.request_account_deletion(user)
      {:ok, user} = Accounts.cancel_account_deletion(user)

      refute Accounts.deletion_scheduled?(user)
      assert is_nil(user.deletion_scheduled_at)
    end
  end

  describe "purge_due_account_deletions/0" do
    test "deletes due accounts and runs the host delete callback" do
      put_config(callbacks: Dwarpal.TestCallbacks)
      user = confirmed_user_fixture()
      {:ok, user, _} = Accounts.request_account_deletion(user)
      :ok = backdate(user)

      assert {1, 0} = Accounts.purge_due_account_deletions()
      assert_received {:delete_user_data, id}
      assert id == user.id
      assert is_nil(repo().get(User, user.id))
    end

    test "leaves accounts whose grace window has not passed" do
      user = confirmed_user_fixture()
      {:ok, _user, _} = Accounts.request_account_deletion(user)

      assert {0, 0} = Accounts.purge_due_account_deletions()
      refute is_nil(repo().get(User, user.id))
    end

    test "a host callback that fails aborts the purge and keeps the account" do
      put_config(callbacks: Dwarpal.FailingDeleteCallbacks)
      user = confirmed_user_fixture()
      {:ok, user, _} = Accounts.request_account_deletion(user)
      :ok = backdate(user)

      assert {0, 1} = Accounts.purge_due_account_deletions()
      refute is_nil(repo().get(User, user.id))
    end

    test "a host callback that raises is treated as a failure" do
      put_config(callbacks: Dwarpal.RaisingDeleteCallbacks)
      user = confirmed_user_fixture()
      {:ok, user, _} = Accounts.request_account_deletion(user)
      :ok = backdate(user)

      assert {0, 1} = Accounts.purge_due_account_deletions()
      refute is_nil(repo().get(User, user.id))
    end
  end
end
