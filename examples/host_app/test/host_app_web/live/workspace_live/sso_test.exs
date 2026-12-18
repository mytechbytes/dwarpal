defmodule HostAppWeb.WorkspaceLive.SsoTest do
  # async: false — enables SSO and sets the encryption key via global config.
  use HostAppWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Dwarpal.TestHelpers

  alias Dwarpal.Workspaces.{Domain, SsoConnection}

  setup %{conn: conn} do
    original = Dwarpal.Config.get()

    Dwarpal.Config.load!(
      original
      |> Keyword.put(:encryption_key, Base.encode64(:crypto.strong_rand_bytes(32)))
      |> Keyword.put(:sso, Keyword.merge(original[:sso] || [], enabled: true))
    )

    on_exit(fn -> Dwarpal.Config.load!(original) end)

    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "sso-host", name: "SSO Host"})
    verify_domain(workspace, "sso-host.example")

    %{conn: log_in_user(conn, owner), owner: owner, workspace: workspace}
  end

  defp verify_domain(workspace, domain) do
    Dwarpal.Tenant.system(fn ->
      HostApp.Repo.insert!(%Domain{
        workspace_id: workspace.id,
        domain: domain,
        verification_token: "tok",
        verified_at: DateTime.utc_now() |> DateTime.truncate(:second)
      })
    end)
  end

  test "configures and removes a connection", %{conn: conn, workspace: workspace} do
    {:ok, lv, _} = live(conn, ~p"/w/sso-host/sso")
    assert has_element?(lv, "#sso_domains", "sso-host.example")

    lv
    |> form("#sso_form", %{
      "sso" => %{
        "discovery_url" => "https://idp.example.com",
        "client_id" => "client-1",
        "secret" => "shh",
        "enabled" => "true"
      }
    })
    |> render_submit()

    connection =
      Dwarpal.Tenant.system(fn ->
        HostApp.Repo.get_by(SsoConnection, workspace_id: workspace.id)
      end)

    assert connection.client_id == "client-1"
    assert connection.enabled
    assert SsoConnection.client_secret(connection) == "shh"

    lv |> element("#sso_delete") |> render_click()

    assert nil ==
             Dwarpal.Tenant.system(fn ->
               HostApp.Repo.get_by(SsoConnection, workspace_id: workspace.id)
             end)
  end

  test "sign-in page shows the SSO option", %{} do
    assert {:ok, _lv, html} = build_conn() |> live(~p"/users/log-in")
    assert html =~ "login_form_sso"
  end

  describe "the SSO controller" do
    setup %{owner: owner, workspace: workspace} do
      {:ok, _} =
        Dwarpal.Sso.configure(workspace_scope(owner, workspace), %{
          discovery_url: "https://idp.example.com",
          client_id: "client-1",
          secret: "shh",
          enabled: true
        })

      :ok
    end

    test "starts and completes sign-in through the provider seam" do
      Dwarpal.Config.load!(
        Dwarpal.Config.get()
        |> Keyword.put(
          :sso,
          enabled: true,
          authorize_fun: fn _config ->
            {:ok, %{url: "https://idp.example.com/auth", session_params: %{}}}
          end,
          callback_fun: fn _config, _params ->
            {:ok, %{user: %{"sub" => "s1", "email" => "worker@sso-host.example"}}}
          end
        )
      )

      start = post(build_conn(), ~p"/sso/start", %{"email" => "worker@sso-host.example"})
      assert redirected_to(start) == "https://idp.example.com/auth"

      callback = get(recycle_session(start), ~p"/sso/callback", %{"code" => "c"})
      assert redirected_to(callback) == ~p"/"
      assert get_session(callback, :user_token)
    end
  end

  # Keep the session (and its stashed SSO state) across the redirect.
  defp recycle_session(conn) do
    build_conn()
    |> Plug.Test.init_test_session(Plug.Conn.get_session(conn))
  end
end
