defmodule HostAppWeb.UserLive.PasskeysTest do
  # async: false — turns passkeys on through global config.
  use HostAppWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Dwarpal.Passkeys

  # Stand in for the WebAuthn crypto: the registration ceremony yields a
  # credential whose id is the (decoded) attestationObject the test sends, so a
  # test can choose it; authentication always verifies.
  def stub_register(credential_id, _client_data, _challenge) do
    attested = %Wax.AttestedCredentialData{
      credential_id: credential_id,
      credential_public_key: %{1 => 2, 3 => -7},
      aaguid: <<0::128>>
    }

    {:ok, {auth_data(0, attested), {:none, nil, nil}}}
  end

  def stub_authenticate(_cred_id, _auth, _sig, _client, _challenge, _creds) do
    {:ok, auth_data(1, nil)}
  end

  defp auth_data(sign_count, attested) do
    %Wax.AuthenticatorData{
      rp_id_hash: <<0::256>>,
      flag_user_present: true,
      flag_user_verified: true,
      flag_backup_eligible: false,
      flag_credential_backed_up: false,
      flag_attested_credential_data: attested != nil,
      flag_extension_data_included: false,
      sign_count: sign_count,
      attested_credential_data: attested,
      extensions: nil,
      raw_bytes: <<>>
    }
  end

  defp b64(s), do: Base.url_encode64(s, padding: false)

  defp enable_passkeys do
    original = Dwarpal.Config.get()

    passkeys =
      Keyword.merge(original[:passkeys] || [],
        enabled: true,
        rp_id: "localhost",
        origin: "http://localhost:4000",
        register_verify: &__MODULE__.stub_register/3,
        authenticate_verify: &__MODULE__.stub_authenticate/6
      )

    Dwarpal.Config.load!(Keyword.put(original, :passkeys, passkeys))
    original
  end

  setup %{conn: conn} do
    original = enable_passkeys()
    on_exit(fn -> Dwarpal.Config.load!(original) end)
    %{conn: conn, user: confirmed_user_fixture()}
  end

  # Register a passkey the way the UI would, through the stubbed ceremony.
  defp register_passkey(user, credential_id, label) do
    {challenge, _options} = Passkeys.registration_options(user)

    {:ok, passkey} =
      Passkeys.register(
        user,
        %{"attestationObject" => b64(credential_id), "clientDataJSON" => b64("c")},
        challenge,
        label
      )

    passkey
  end

  describe "settings screen" do
    test "registers and removes a passkey", %{conn: conn, user: user} do
      conn = log_in_user(conn, user)
      {:ok, lv, _} = live(conn, ~p"/users/settings/passkeys")
      assert has_element?(lv, "#passkeys_ready")
      assert has_element?(lv, "#no_passkeys")

      lv |> element("#add_passkey_button") |> render_click()

      lv
      |> form("#add_passkey_form", %{"passkey" => %{"label" => "My Laptop"}})
      |> render_submit()

      assert_push_event(lv, "passkey-register", %{"challenge" => _, "user" => _})

      render_hook(lv, "registered", %{
        "attestationObject" => b64("cred-1"),
        "clientDataJSON" => b64("c")
      })

      assert has_element?(lv, "#passkey_list", "My Laptop")
      refute has_element?(lv, "#add_passkey_form")
      [passkey] = Passkeys.list(user)

      lv |> element("#delete_passkey_#{passkey.id}") |> render_click()
      assert has_element?(lv, "#no_passkeys")
      assert Passkeys.list(user) == []
    end

    test "searches by name and filters by use", %{conn: conn, user: user} do
      register_passkey(user, "cred-a", "Work laptop")
      register_passkey(user, "cred-b", "Phone")

      conn = log_in_user(conn, user)
      {:ok, lv, _} = live(conn, ~p"/users/settings/passkeys?q=phone")
      assert has_element?(lv, "#passkey_list", "Phone")
      refute has_element?(lv, "#passkey_list", "Work laptop")

      {:ok, lv, _} = live(conn, ~p"/users/settings/passkeys?use[]=used")
      assert render(lv) =~ "No passkeys match"
      assert has_element?(lv, "#applied_filters", "Used")
    end

    test "shows unavailable when passkeys are off", %{conn: conn, user: user} do
      original = Dwarpal.Config.get()
      off = Keyword.put(original[:passkeys], :enabled, false)
      Dwarpal.Config.load!(Keyword.put(original, :passkeys, off))

      conn = log_in_user(conn, user)
      {:ok, lv, _} = live(conn, ~p"/users/settings/passkeys")
      assert has_element?(lv, "#passkeys_unavailable")
    end
  end

  describe "sign in with a passkey" do
    test "authenticates and logs the user in", %{conn: conn, user: user} do
      register_passkey(user, "cred-1", "Laptop")

      {:ok, lv, _} = live(conn, ~p"/users/log-in")

      lv
      |> element("#login_form_passkey")
      |> render_submit(%{"user" => %{"email" => user.email}})

      assert_push_event(lv, "passkey-authenticate", %{"allowCredentials" => [_ | _]})

      render_hook(lv, "passkey_result", %{
        "credentialId" => b64("cred-1"),
        "authenticatorData" => b64("a"),
        "signature" => b64("s"),
        "clientDataJSON" => b64("c")
      })

      assert_push_event(lv, "passkey-complete", %{token: token})

      # The browser hands the signed token to the session controller.
      conn = post(build_conn(), ~p"/users/passkey", %{"token" => token})
      assert redirected_to(conn) == "/"
      assert get_session(conn, :user_token)
    end

    test "shows a message when the email has no passkey", %{conn: conn, user: user} do
      {:ok, lv, _} = live(conn, ~p"/users/log-in")

      lv
      |> element("#login_form_passkey")
      |> render_submit(%{"user" => %{"email" => user.email}})

      assert render(lv) =~ "No passkey was found"
    end

    test "the finalize route refuses a bad token", %{conn: conn} do
      conn = post(conn, ~p"/users/passkey", %{"token" => "not-a-real-token"})
      assert redirected_to(conn) == ~p"/users/log-in"
      refute get_session(conn, :user_token)
    end
  end
end
