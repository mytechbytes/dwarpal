defmodule Dwarpal.ImpersonationCredentialsTest do
  # async: false - sets the global impersonation and re-authentication config.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers
  import Plug.Conn

  alias Dwarpal.{Accounts, ApiTokens, Identities, Impersonation, Passkeys, Reauth, Scope}
  alias Dwarpal.TwoFactor
  alias Dwarpal.Accounts.ApiToken
  alias Dwarpal.Auth.LiveHooks

  @secret String.duplicate("s", 64)

  setup do
    put_config(impersonation: [enabled: true, ttl_seconds: 1800])
    {:ok, operator} = Dwarpal.Platform.grant(confirmed_user_fixture(), "platform_admin")
    target = confirmed_user_fixture()
    session = %{Impersonation.session_key() => Impersonation.overlay(operator, target)}
    scope = Impersonation.apply(Scope.for_user(operator), session)

    %{scope: scope, target: target, viewed: scope.user}
  end

  test "the viewed person is marked", %{viewed: viewed, target: target} do
    assert viewed.id == target.id
    assert viewed.credential_lock == :impersonation
    refute target.credential_lock
  end

  test "no API token is created", %{viewed: viewed} do
    assert {:error, changeset} = ApiTokens.create_personal_token(viewed, %{"name" => "planted"})
    assert %{name: [_]} = errors_on(changeset)
    assert TestRepo.all(ApiToken) == []
  end

  test "the password, email and account are left alone", %{viewed: viewed, target: target} do
    attrs = %{"password" => "operator chosen password 1"}
    assert {:error, _} = Accounts.update_user_password(viewed, "", attrs)

    assert {:error, _} =
             Accounts.request_user_email_change(viewed, "", %{"email" => "o@evil.example"}, & &1)

    assert Accounts.update_user_email(viewed, "token") == :error
    assert_raise Dwarpal.ForbiddenError, fn -> Accounts.request_account_deletion(viewed) end
    assert_raise Dwarpal.ForbiddenError, fn -> Accounts.cancel_account_deletion(viewed) end

    assert Accounts.get_user!(target.id).hashed_password == target.hashed_password
    assert Accounts.get_user!(target.id).email == target.email
  end

  test "two-factor, passkeys and providers are left alone", %{viewed: viewed} do
    for change <- [
          fn -> TwoFactor.begin_enrollment(viewed) end,
          fn -> TwoFactor.confirm_enrollment(viewed, "000000") end,
          fn -> TwoFactor.disable(viewed, force: true) end,
          fn -> TwoFactor.regenerate_recovery_codes(viewed) end,
          fn -> Passkeys.registration_options(viewed) end,
          fn -> Passkeys.delete(viewed, Ecto.UUID.generate()) end,
          fn -> Identities.unlink_identity(viewed, :google) end
        ] do
      assert_raise Dwarpal.ForbiddenError, change
    end

    assert Identities.link_identity(viewed, :google, %{uid: "operator"}) ==
             {:error, :impersonating}
  end

  for reauth? <- [true, false] do
    describe "with reauth #{reauth?}" do
      setup do
        put_config(reauth: [enabled: unquote(reauth?)])
        :ok
      end

      test "the built-in controller guard answers 403", %{scope: scope} do
        conn =
          :get
          |> Plug.Test.conn("/")
          |> Map.put(:secret_key_base, @secret)
          |> assign(:current_scope, scope)
          |> Reauth.require_recent_auth(builtin: true)

        assert conn.halted
        assert conn.status == 403
      end

      test "the built-in screen guard halts its events", %{scope: scope} do
        socket = %Phoenix.LiveView.Socket{
          router: __MODULE__,
          assigns: %{__changed__: %{}, flash: %{}, current_scope: scope},
          private: %{lifecycle: %Phoenix.LiveView.Lifecycle{}, live_temp: %{}}
        }

        opts = [events: ["create"], builtin: true]

        assert {:cont, socket} =
                 LiveHooks.on_mount({:require_recent_auth, opts}, %{}, %{}, socket)

        [hook] =
          Enum.filter(socket.private.lifecycle.handle_event, &(&1.id == :dwarpal_reauth))

        assert {:halt, _} = hook.function.("create", %{}, socket)
      end
    end
  end
end
