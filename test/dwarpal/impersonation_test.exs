defmodule Dwarpal.ImpersonationTest do
  # async: false — sets the global impersonation config (enable flag, ttl).
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers
  import Plug.Conn

  alias Dwarpal.{Accounts, Auth, Impersonation, Scope}

  @secret String.duplicate("s", 64)
  @key Impersonation.session_key()

  defp new_conn do
    :get
    |> Plug.Test.conn("/")
    |> Map.put(:secret_key_base, @secret)
    |> Plug.Test.init_test_session(%{})
  end

  # A connection carrying `scope` as the current operator.
  defp operator_conn(scope), do: assign(new_conn(), :current_scope, scope)

  defp platform_admin do
    {:ok, admin} = Dwarpal.Platform.grant(confirmed_user_fixture(), "platform_admin")
    admin
  end

  defp started_events(actor) do
    scope = Scope.for_user(platform_reader())
    Dwarpal.Audit.list_platform(scope, action: "user.impersonation_started", actor: actor.id)
  end

  defp stopped_events(actor_id) do
    scope = Scope.for_user(platform_reader())
    Dwarpal.Audit.list_platform(scope, action: "user.impersonation_stopped", actor: actor_id)
  end

  defp platform_reader do
    {:ok, reader} = Dwarpal.Platform.grant(confirmed_user_fixture(), "platform_admin")
    reader
  end

  setup do
    put_config(impersonation: [enabled: true, ttl_seconds: 1800])
    :ok
  end

  describe "enabled?/ensure_enabled" do
    test "reflects the setting" do
      assert Impersonation.enabled?()
      assert Impersonation.ensure_enabled() == :ok
    end

    test "off when the flag is off" do
      put_config(impersonation: [enabled: false, ttl_seconds: 1800])
      refute Impersonation.enabled?()
      assert Impersonation.ensure_enabled() == {:error, :disabled}
    end
  end

  describe "ensure_allowed/2" do
    test "allows an operator to impersonate a plain user" do
      admin = platform_admin()
      target = confirmed_user_fixture()
      assert Impersonation.ensure_allowed(Scope.for_user(admin), target) == :ok
    end

    test "refuses a user without the permission" do
      plain = confirmed_user_fixture()
      target = confirmed_user_fixture()
      assert Impersonation.ensure_allowed(Scope.for_user(plain), target) == {:error, :forbidden}
    end

    test "refuses impersonating yourself" do
      admin = platform_admin()
      assert Impersonation.ensure_allowed(Scope.for_user(admin), admin) == {:error, :self}
    end

    test "refuses impersonating another platform operator" do
      admin = platform_admin()
      {:ok, support} = Dwarpal.Platform.grant(confirmed_user_fixture(), "support")

      assert Impersonation.ensure_allowed(Scope.for_user(admin), support) ==
               {:error, :forbidden_target}
    end
  end

  describe "overlay/2 and active/1" do
    test "overlay carries both ids and an expiry in the future" do
      admin = platform_admin()
      target = confirmed_user_fixture()
      overlay = Impersonation.overlay(admin, target)

      assert overlay["user_id"] == target.id
      assert overlay["impersonator_id"] == admin.id
      assert overlay["expires_at"] > System.system_time(:second)
    end

    test "active returns a live overlay and ignores an expired one" do
      overlay = %{"user_id" => "u", "impersonator_id" => "a", "expires_at" => now() + 100}
      assert Impersonation.active(%{@key => overlay}) == overlay

      expired = %{overlay | "expires_at" => now() - 1}
      assert Impersonation.active(%{@key => expired}) == nil
      assert Impersonation.active(%{}) == nil
      assert Impersonation.active(nil) == nil
    end
  end

  describe "apply/2" do
    test "overlays the target with the operator as impersonator" do
      admin = platform_admin()
      target = confirmed_user_fixture()
      session = %{@key => Impersonation.overlay(admin, target)}

      scope = Impersonation.apply(Scope.for_user(admin), session)

      assert scope.user.id == target.id
      assert scope.impersonator.id == admin.id
      assert Scope.impersonating?(scope)
    end

    test "falls back to the operator when the overlay has expired" do
      admin = platform_admin()
      target = confirmed_user_fixture()
      expired = %{Impersonation.overlay(admin, target) | "expires_at" => now() - 1}

      scope = Impersonation.apply(Scope.for_user(admin), %{@key => expired})

      assert scope.user.id == admin.id
      refute Scope.impersonating?(scope)
    end

    test "falls back when the operator no longer holds the permission" do
      plain = confirmed_user_fixture()
      target = confirmed_user_fixture()
      session = %{@key => Impersonation.overlay(plain, target)}

      scope = Impersonation.apply(Scope.for_user(plain), session)

      assert scope.user.id == plain.id
      refute Scope.impersonating?(scope)
    end

    test "falls back when the target no longer exists" do
      admin = platform_admin()
      session = %{@key => %{"user_id" => Ecto.UUID.generate(), "expires_at" => now() + 100}}

      scope = Impersonation.apply(Scope.for_user(admin), session)

      assert scope.user.id == admin.id
      refute Scope.impersonating?(scope)
    end

    test "returns the base scope untouched when there is no overlay" do
      admin = platform_admin()
      base = Scope.for_user(admin)
      assert Impersonation.apply(base, %{}) == base
    end

    test "returns an anonymous scope untouched" do
      base = Scope.new()

      assert Impersonation.apply(base, %{@key => %{"user_id" => "x", "expires_at" => now() + 9}}) ==
               base
    end
  end

  describe "Auth.impersonate/2" do
    test "writes the overlay to the session and audits the start" do
      admin = platform_admin()
      target = confirmed_user_fixture()

      conn = Auth.impersonate(operator_conn(Scope.for_user(admin)), target)

      overlay = get_session(conn, @key)
      assert overlay["user_id"] == target.id
      assert overlay["impersonator_id"] == admin.id

      assert [event] = started_events(admin)
      assert event.metadata["target_id"] == target.id
    end

    test "records the real operator as actor while already impersonating" do
      admin = platform_admin()
      first = confirmed_user_fixture()
      second = confirmed_user_fixture()

      # The current scope is already an impersonation of `first`.
      impersonating = %{Scope.for_user(first) | impersonator: admin}
      conn = Auth.impersonate(operator_conn(impersonating), second)

      assert get_session(conn, @key)["user_id"] == second.id
      assert [event] = started_events(admin)
      assert event.metadata["target_id"] == second.id
    end
  end

  describe "Auth.stop_impersonating/1" do
    test "drops the overlay and audits the stop" do
      admin = platform_admin()
      target = confirmed_user_fixture()

      conn =
        Scope.for_user(admin)
        |> operator_conn()
        |> Auth.impersonate(target)
        |> Auth.stop_impersonating()

      refute get_session(conn, @key)
      assert [event] = stopped_events(admin.id)
      assert event.metadata["target_id"] == target.id
    end

    test "does nothing when no impersonation is active" do
      admin = platform_admin()
      conn = Auth.stop_impersonating(operator_conn(Scope.for_user(admin)))

      refute get_session(conn, @key)
      assert stopped_events(admin.id) == []
    end
  end

  describe "fetch_current_scope_for_user/2" do
    test "resolves the scope to the impersonated user" do
      admin = platform_admin()
      target = confirmed_user_fixture()
      token = Accounts.generate_user_session_token(admin)

      conn =
        new_conn()
        |> put_session(:user_token, token)
        |> put_session(@key, Impersonation.overlay(admin, target))
        |> Auth.fetch_current_scope_for_user([])

      scope = conn.assigns.current_scope
      assert scope.user.id == target.id
      assert scope.impersonator.id == admin.id
    end

    test "stays the operator with no overlay" do
      admin = platform_admin()
      token = Accounts.generate_user_session_token(admin)

      conn =
        new_conn()
        |> put_session(:user_token, token)
        |> Auth.fetch_current_scope_for_user([])

      scope = conn.assigns.current_scope
      assert scope.user.id == admin.id
      refute Scope.impersonating?(scope)
    end
  end

  defp now, do: System.system_time(:second)
end
