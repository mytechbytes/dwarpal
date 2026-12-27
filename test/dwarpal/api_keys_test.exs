defmodule Dwarpal.ApiKeysTest do
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{ApiKeys, Scope, Webhooks}
  alias Dwarpal.ApiKeys.ApiKey

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "key-co"})
    configure()
    %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
  end

  defp configure(extra \\ []) do
    put_config(
      encryption_key: Base.encode64(:crypto.strong_rand_bytes(32)),
      api_keys:
        Keyword.merge(
          [scopes: ["inquiry:create", "inquiry:read"], modes: [:bearer, :signed]],
          extra
        )
    )
  end

  defp key(scope, mode \\ "bearer", scopes \\ ["inquiry:create"]) do
    {:ok, key, secret} = ApiKeys.create(scope, %{name: "Site", mode: mode, scopes: scopes})
    {key, secret}
  end

  defp request(headers, body \\ "") do
    Enum.reduce(headers, Plug.Test.conn(:post, "/", body), fn {name, value}, conn ->
      Plug.Conn.put_req_header(conn, name, value)
    end)
  end

  defp bearer(secret, needed \\ "inquiry:create"),
    do: [{"authorization", "Bearer " <> secret}] |> request() |> ApiKeys.require_api_key(needed)

  defp signed(key, secret, body, opts \\ []) do
    prefix = opts[:prefix] || "x-dwarpal"
    ts = opts[:timestamp] || System.os_time(:second)

    [
      {"#{prefix}-key", key.key_id},
      {"#{prefix}-timestamp", to_string(ts)},
      {"#{prefix}-signature", Webhooks.sign(secret, ts, opts[:signed] || body)}
    ]
    |> request(body)
    |> ApiKeys.require_api_key(nil)
  end

  test "is off until scopes are declared", %{scope: scope} do
    {_, secret} = key(scope)
    put_config(api_keys: [scopes: []])

    refute ApiKeys.enabled?()
    assert bearer(secret).status == 401
  end

  test "a bearer key gets a workspace scope with no user", %{scope: scope, workspace: workspace} do
    {key, secret} = key(scope)
    assert "dwk_" <> _ = secret
    refute TestRepo.get!(ApiKey, key.id).secret_hash == secret

    assert %{halted: false, assigns: %{current_scope: given}} = bearer(secret)
    assert %Scope{user: nil, workspace: %{id: id}} = given
    assert id == workspace.id
    assert Dwarpal.can?(given, "inquiry:create")
    refute Dwarpal.can?(given, "inquiry:read")
    assert TestRepo.get!(ApiKey, key.id).last_used_at

    assert bearer(secret, "inquiry:read").status == 403
    assert bearer("dwk_wrong").status == 401
    assert ApiKeys.require_api_key(request([]), nil).status == 401
  end

  test "holds only scopes its creator has", %{scope: scope} do
    limited = %{scope | permissions: MapSet.new(["api_keys:manage", "inquiry:read"])}

    assert ApiKeys.grantable_scopes(limited) == ["inquiry:read"]

    assert {:error, %Ecto.Changeset{}} =
             ApiKeys.create(limited, %{name: "x", scopes: ["inquiry:create"]})

    assert {:error, _} = ApiKeys.create(scope, %{name: "x", scopes: []})
    assert {:error, _} = ApiKeys.create(scope, %{name: "", scopes: ["inquiry:read"]})

    assert {:error, _} =
             ApiKeys.create(scope, %{name: "x", scopes: ["inquiry:read"], expires_in_days: "x"})

    assert ApiKeys.create(%{scope | permissions: MapSet.new()}, %{}) == {:error, :forbidden}
  end

  test "checks a signed request against its exact body", %{scope: scope} do
    {key, secret} = key(scope, "signed")
    body = ~s({"name":"Asha"})

    refute signed(key, secret, body).halted
    assert signed(key, secret, body, signed: "other").status == 401

    stale = signed(key, secret, body, timestamp: System.os_time(:second) - 301)
    assert stale.status == 401
    assert stale.resp_body =~ "stale"
  end

  test "keeps a body that was already parsed" do
    conn = Plug.Test.conn(:post, "/", "abc")
    assert {:ok, "abc", conn} = ApiKeys.read_body(conn, [])
    assert IO.iodata_to_binary(conn.private.dwarpal_raw_body) == "abc"
  end

  test "an imported PrathamDesk key keeps working", %{workspace: workspace} do
    configure(header_prefix: "x-pratham")

    {:ok, key} =
      ApiKeys.import_signed_key(workspace, %{
        name: "Old site",
        key_id: "ak_existing",
        secret: "sk_existing",
        scopes: ["inquiry:create"]
      })

    refute signed(key, "sk_existing", "{}", prefix: "x-pratham").halted
  end

  describe "version 2 signatures" do
    setup %{scope: scope} do
      {key, secret} = key(scope, "signed")
      %{key: key, secret: secret}
    end

    defp send_signed(key, signature, ts, method, url, body) do
      Plug.Test.conn(method, url, body)
      |> Plug.Conn.put_req_header("x-dwarpal-key", key.key_id)
      |> Plug.Conn.put_req_header("x-dwarpal-timestamp", to_string(ts))
      |> Plug.Conn.put_req_header("x-dwarpal-signature", signature)
      |> ApiKeys.require_api_key(nil)
    end

    test "cover the method, path, query and body", %{key: key, secret: secret} do
      ts = System.os_time(:second)
      signature = ApiKeys.sign(secret, ts, "post", "https://app.test/a?x=1", "{}")

      refute send_signed(key, signature, ts, :post, "/a?x=1", "{}").halted

      for {method, url, body} <- [
            {:delete, "/a?x=1", "{}"},
            {:post, "/b?x=1", "{}"},
            {:post, "/a?x=2", "{}"},
            {:post, "/a?x=1", "[]"}
          ] do
        assert send_signed(key, signature, ts, method, url, body).status == 401
      end
    end

    test "are the only ones accepted once the old kind is off", %{key: key, secret: secret} do
      put_config(
        api_keys: [scopes: ["inquiry:create"], modes: [:signed], accept_legacy_signatures: false]
      )

      ts = System.os_time(:second)

      assert signed(key, secret, "{}").status == 401

      refute send_signed(key, ApiKeys.sign(secret, ts, "POST", "/", "{}"), ts, :post, "/", "{}").halted
    end
  end

  test "stops when disabled, expired, or the workspace is not in use", ctx do
    {key, secret} = key(ctx.scope)

    {:ok, _} = ApiKeys.set_enabled(ctx.scope, key.id, false)
    assert bearer(secret).status == 401
    {:ok, _} = ApiKeys.set_enabled(ctx.scope, key.id, true)
    refute bearer(secret).halted

    TestRepo.query!("UPDATE dwarpal_workspaces SET status = 'suspended'")
    assert bearer(secret).status == 401
    TestRepo.query!("UPDATE dwarpal_workspaces SET status = 'active', deleted_at = now()")
    assert bearer(secret).status == 401
    TestRepo.query!("UPDATE dwarpal_workspaces SET deleted_at = NULL")

    TestRepo.query!("UPDATE dwarpal_api_keys SET expires_at = now() - interval '1 day'")
    assert bearer(secret).status == 401
  end

  test "is rate limited per key", %{scope: scope} do
    put_config(rate_limits: [api_key: {2, :minute}])
    {_, one} = key(scope)
    {_, two} = key(scope)

    refute bearer(one).halted
    refute bearer(one).halted
    assert %{status: 429} = limited = bearer(one)
    assert Plug.Conn.get_resp_header(limited, "retry-after") != []
    refute bearer(two).halted
  end

  test "another workspace cannot read or touch them", %{scope: scope} do
    {key, _} = key(scope)
    other = confirmed_user_fixture()
    theirs = workspace_scope(other, workspace_fixture(other, %{slug: "other-key-co"}))

    assert ApiKeys.list(theirs) == []
    assert ApiKeys.delete(theirs, key.id) == {:error, :not_found}
    assert ApiKeys.set_enabled(theirs, key.id, false) == {:error, :not_found}
    assert [_] = ApiKeys.list(scope)
    assert ApiKeys.delete(scope, key.id) == :ok
  end

  test "bad config stops boot" do
    for keys <- [[scopes: ["members:manage"]], [scopes: ["a:b"], modes: [:signed]]] do
      assert_raise ArgumentError, ~r/api_keys/, fn ->
        Dwarpal.Config.validate!(repo: MyApp.Repo, api_keys: keys)
      end
    end
  end
end
