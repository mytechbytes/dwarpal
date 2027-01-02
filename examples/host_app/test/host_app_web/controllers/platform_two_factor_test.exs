defmodule HostAppWeb.PlatformTwoFactorTest do
  # async: false — changes the global two-factor and impersonation settings.
  use HostAppWeb.ConnCase, async: false

  alias Dwarpal.TwoFactor

  setup do
    original = Dwarpal.Config.get()

    required =
      Keyword.update!(original, :two_factor, &Keyword.put(&1, :require_for_platform_roles, true))

    Dwarpal.Config.load!(required)
    on_exit(fn -> Dwarpal.Config.load!(original) end)

    {:ok, admin} = Dwarpal.Platform.grant(confirmed_user_fixture(), "platform_admin")
    %{admin: admin, setup_path: Dwarpal.Config.get([:two_factor, :setup_path])}
  end

  defp enroll(user) do
    %{secret: secret} = TwoFactor.begin_enrollment(user)
    code = secret |> Base.decode32!(padding: false) |> NimbleTOTP.verification_code()
    {:ok, _} = TwoFactor.confirm_enrollment(user, code)
    user
  end

  describe "GET /admin/export/:list" do
    for list <- ~w(users workspaces roles audit) do
      test "#{list} sends an admin who has not enrolled to set two-factor up", %{
        conn: conn,
        admin: admin,
        setup_path: setup_path
      } do
        conn = conn |> log_in_user(admin) |> get("/admin/export/#{unquote(list)}?format=csv")

        assert redirected_to(conn) == setup_path
        assert get_resp_header(conn, "content-disposition") == []
      end

      test "#{list} is sent to an admin who has enrolled", %{conn: conn, admin: admin} do
        conn =
          conn
          |> log_in_user(enroll(admin))
          |> get("/admin/export/#{unquote(list)}?format=csv")

        assert response(conn, 200)
        assert [_] = get_resp_header(conn, "content-disposition")
      end
    end
  end

  describe "POST /impersonate/:user_id" do
    setup do
      Dwarpal.Settings.put("impersonation.enabled", true)
      HostAppWeb.SettingsCache.settle()
      on_exit(&Dwarpal.Settings.reset/0)

      %{target: confirmed_user_fixture()}
    end

    test "sends an admin who has not enrolled to set two-factor up", %{
      conn: conn,
      admin: admin,
      target: target,
      setup_path: setup_path
    } do
      conn = conn |> log_in_user(admin) |> post(~p"/impersonate/#{target.id}")

      assert redirected_to(conn) == setup_path
      refute get_session(conn, "dwarpal_impersonation")
    end

    test "starts for an admin who has enrolled", %{conn: conn, admin: admin, target: target} do
      conn = conn |> log_in_user(enroll(admin)) |> post(~p"/impersonate/#{target.id}")

      assert get_session(conn, "dwarpal_impersonation")["user_id"] == target.id
    end
  end

  describe "a workspace that requires two-factor" do
    test "sends a member who has not enrolled away from its downloads", %{
      conn: conn,
      setup_path: setup_path
    } do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "two-factor-co"})

      Dwarpal.Tenant.system(fn ->
        workspace
        |> Ecto.Changeset.change(
          two_factor_roles: ["*"],
          two_factor_since: DateTime.utc_now(:second)
        )
        |> HostApp.Repo.update!()
      end)

      conn = log_in_user(conn, owner)

      for path <- ~w(export/members settings/export audit/export.csv) do
        response = get(conn, "/w/two-factor-co/#{path}?format=csv")

        assert redirected_to(response) == setup_path, path
        assert get_resp_header(response, "content-disposition") == [], path
      end
    end
  end
end
