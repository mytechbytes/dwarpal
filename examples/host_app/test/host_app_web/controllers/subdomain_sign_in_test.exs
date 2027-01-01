defmodule HostAppWeb.SubdomainSignInTest do
  # Sign-in started on a workspace's subdomain ends there, although providers and
  # emailed links always come back to the main host.
  use HostAppWeb.ConnCase, async: false

  alias Dwarpal.{Accounts, TestHelpers, TwoFactor}
  alias Dwarpal.Workspaces.Domain

  # A provider that fails is logged; keep the output clean.
  @moduletag :capture_log

  @base "example.test"
  @host "own-host.example.test"
  @google_callback "/auth/google/callback?state=fake-state&code=abc"

  setup do
    original = Dwarpal.Config.get()
    on_exit(fn -> Dwarpal.Config.load!(original) end)

    original
    |> Keyword.update(:workspace, [], fn workspace ->
      Keyword.merge(workspace,
        dashboard_path: "/dashboard",
        subdomain: Keyword.merge(workspace[:subdomain] || [], base: @base)
      )
    end)
    |> Dwarpal.Config.load!()

    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "own-host"})
    %{owner: owner, workspace: workspace}
  end

  defp on_host(conn, host), do: %{conn | host: host}

  # The next request of the same browser, which may be on another host: the
  # session cookie is shared between them.
  defp next(conn, host), do: conn |> recycle() |> on_host(host)

  defp visit_sign_in(host), do: build_conn() |> on_host(host) |> get("/users/log-in")

  # Where the workspace's host is, with the scheme and port the app is served on.
  defp there(path) do
    uri = URI.parse(HostAppWeb.Endpoint.url())
    URI.to_string(%URI{scheme: uri.scheme, host: @host, port: uri.port, path: path})
  end

  defp google(conn, email) do
    stub_oauth_user(oauth_claims(%{"email" => email}))
    conn = conn |> next(@host) |> get("/auth/google")
    conn |> next(@base) |> get(@google_callback)
  end

  defp with_two_factor(user) do
    %{secret: secret} = TwoFactor.begin_enrollment(user)
    secret = Base.decode32!(secret, padding: false)

    {:ok, [recovery | _]} =
      TwoFactor.confirm_enrollment(user, NimbleTOTP.verification_code(secret))

    recovery
  end

  test "Google returns to the workspace's dashboard" do
    conn = visit_sign_in(@host) |> google(oauth_claims()["email"])

    assert redirected_to(conn) == there("/dashboard")
    assert get_session(conn, :user_token)
  end

  test "Google returns to the page that was asked for" do
    asked = build_conn() |> on_host(@host) |> get("/users/settings")
    assert redirected_to(asked) == "/users/log-in"

    conn = asked |> next(@host) |> get("/users/log-in") |> google(oauth_claims()["email"])

    assert redirected_to(conn) == there("/users/settings")
  end

  test "Microsoft returns there too" do
    stub_oauth_user(oauth_claims())
    conn = visit_sign_in(@host) |> next(@host) |> get("/auth/microsoft")

    conn =
      conn |> next(@base) |> get("/auth/microsoft/callback?state=fake-state&code=abc")

    assert redirected_to(conn) == there("/dashboard")
  end

  test "Google with a second factor returns there after the code", %{owner: owner} do
    recovery = with_two_factor(owner)

    conn = visit_sign_in(@host) |> google(owner.email)
    assert redirected_to(conn) == "/users/two-factor"

    conn =
      conn |> next(@base) |> post("/users/two-factor", %{"two_factor" => %{"code" => recovery}})

    assert redirected_to(conn) == there("/dashboard")
  end

  test "single sign-on returns there", %{workspace: workspace, owner: owner} do
    Dwarpal.Config.get()
    |> Keyword.put(:encryption_key, Base.encode64(:crypto.strong_rand_bytes(32)))
    |> Keyword.put(:sso,
      enabled: true,
      authorize_fun: fn _ ->
        {:ok, %{url: "https://idp.example.com/auth", session_params: %{}}}
      end,
      callback_fun: fn _, _ ->
        {:ok, %{user: %{"sub" => "s1", "email" => "worker@own-host.example"}}}
      end
    )
    |> Dwarpal.Config.load!()

    Dwarpal.Tenant.system(fn ->
      HostApp.Repo.insert!(%Domain{
        workspace_id: workspace.id,
        domain: "own-host.example",
        verification_token: "tok",
        verified_at: DateTime.utc_now() |> DateTime.truncate(:second)
      })
    end)

    {:ok, _} =
      Dwarpal.Sso.configure(workspace_scope(owner, workspace), %{
        discovery_url: "https://idp.example.com",
        client_id: "client-1",
        secret: "shh",
        enabled: true
      })

    start =
      visit_sign_in(@host)
      |> next(@host)
      |> post("/sso/start", %{"email" => "worker@own-host.example"})

    conn = start |> next(@base) |> get("/sso/callback", %{"code" => "c"})
    assert redirected_to(conn) == there("/dashboard")
  end

  test "an emailed link returns there", %{owner: owner} do
    token = extract_user_token(&Accounts.deliver_login_instructions(owner, &1))

    conn =
      visit_sign_in(@host)
      |> next(@base)
      |> post("/users/log-in", %{"user" => %{"token" => token}})

    assert redirected_to(conn) == there("/dashboard")
  end

  test "a password stays on the host it was typed on", %{owner: owner} do
    conn =
      visit_sign_in(@host)
      |> next(@host)
      |> post("/users/log-in", %{
        "user" => %{"email" => owner.email, "password" => TestHelpers.valid_user_password()}
      })

    assert redirected_to(conn) == "/"
  end

  test "signing in on the main host afterwards stays there" do
    conn = visit_sign_in(@host) |> next(@base) |> get("/users/log-in")
    stub_oauth_user(oauth_claims())
    conn = conn |> next(@base) |> get("/auth/google") |> next(@base) |> get(@google_callback)

    assert redirected_to(conn) == "/"
  end

  test "a host that is not under the base domain is never returned to" do
    stub_oauth_user(oauth_claims())
    conn = visit_sign_in("example.test.evil.test")
    conn = conn |> next(@base) |> get("/auth/google") |> next(@base) |> get(@google_callback)

    assert redirected_to(conn) == "/"
  end
end
