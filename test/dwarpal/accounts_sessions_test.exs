defmodule Dwarpal.AccountsSessionsTest do
  use Dwarpal.DataCase, async: true

  import Dwarpal.TestHelpers

  alias Dwarpal.Accounts
  alias Dwarpal.Accounts.UserToken

  setup do
    %{user: confirmed_user_fixture()}
  end

  test "a session records the device and address", %{user: user} do
    token =
      Accounts.generate_user_session_token(user,
        user_agent: "Mozilla/5.0 (X11; Linux x86_64) Firefox/127.0",
        ip: "203.0.113.5"
      )

    assert [session] = Accounts.list_user_sessions(user, token)
    assert session.device == "Firefox on Linux"
    assert session.ip == "203.0.113.5"
    assert session.current?
    refute session.remember_me
  end

  test "long values are cut to fit", %{user: user} do
    Accounts.generate_user_session_token(user, user_agent: String.duplicate("a", 400), ip: nil)
    assert [%{ip: nil}] = Accounts.list_user_sessions(user)
    assert [%{user_agent: agent}] = TestRepo.all(UserToken)
    assert String.length(agent) == 255
  end

  test "lists newest first and marks only the current one", %{user: user} do
    first = Accounts.generate_user_session_token(user)
    # inserted_at has second resolution, so make the order certain
    TestRepo.update_all(UserToken,
      set: [inserted_at: DateTime.add(DateTime.utc_now(:second), -3600)]
    )

    second = Accounts.generate_user_session_token(user, remember_me: true)

    assert [newest, oldest] = Accounts.list_user_sessions(user, second)
    assert newest.current? and newest.remember_me
    refute oldest.current?
    assert [%{current?: false}, %{current?: false}] = Accounts.list_user_sessions(user)
    assert [%{current?: true}, _] = Accounts.list_user_sessions(user, second)
    assert first != second
  end

  test "leaves out expired sessions and other users' sessions", %{user: user} do
    other = confirmed_user_fixture()
    Accounts.generate_user_session_token(other)
    Accounts.generate_user_session_token(user)
    old = Accounts.generate_user_session_token(user)

    TestRepo.update_all(from(t in UserToken, where: t.token == ^UserToken.hash(old)),
      set: [inserted_at: ~U[2020-01-01 00:00:00Z]]
    )

    assert [_one] = Accounts.list_user_sessions(user)
  end

  describe "revoke_user_session/2" do
    test "signs out that device only", %{user: user} do
      keep = Accounts.generate_user_session_token(user)
      drop = Accounts.generate_user_session_token(user)
      [%{id: id}] = Enum.reject(Accounts.list_user_sessions(user, keep), & &1.current?)

      assert {:ok, %UserToken{}} = Accounts.revoke_user_session(user, id)
      assert Accounts.get_user_by_session_token(drop) == nil
      assert Accounts.get_user_by_session_token(keep).id == user.id
    end

    test "does not touch another user's session", %{user: user} do
      other = confirmed_user_fixture()
      Accounts.generate_user_session_token(other)
      [%{id: id}] = Accounts.list_user_sessions(other)

      assert Accounts.revoke_user_session(user, id) == :error
      assert [_] = Accounts.list_user_sessions(other)
    end

    test "rejects ids that are not sessions", %{user: user} do
      assert Accounts.revoke_user_session(user, "not-a-uuid") == :error
      assert Accounts.revoke_user_session(user, Ecto.UUID.generate()) == :error
    end

    test "only ends sessions, never emailed tokens", %{user: user} do
      {_url_token, struct} = UserToken.build_email_token(user, "reset_password", user.email)
      saved = TestRepo.insert!(struct)
      assert Accounts.revoke_user_session(user, saved.id) == :error
    end
  end
end
