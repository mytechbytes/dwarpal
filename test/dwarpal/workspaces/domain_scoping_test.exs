defmodule Dwarpal.Workspaces.DomainScopingTest do
  # async: false - sets global config. The test role is a superuser, so row
  # security is skipped and only the queries keep workspaces apart.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers
  import ExUnit.CaptureLog

  alias Dwarpal.Workspaces.{CustomDomains, Domains}

  setup do
    put_config(domains: [enabled: true], custom_domains: [enabled: true])

    [a, b] =
      for _ <- 1..2 do
        owner = confirmed_user_fixture()
        workspace_scope(owner, workspace_fixture(owner))
      end

    %{a: a, b: b}
  end

  test "another workspace's email domain is out of reach", %{a: a, b: b} do
    {:ok, theirs} = Domains.claim_domain(a, "tenant-a.example")

    assert Domains.list(b) == {:ok, []}
    assert Domains.verify_domain(b, theirs.id) == {:error, :not_found}
    assert Domains.set_policy(b, theirs.id, auto_join: true) == {:error, :not_found}
    assert Domains.remove_domain(b, theirs.id) == {:error, :not_found}
    assert {:ok, [_]} = Domains.list(a)
  end

  test "another workspace's custom domain is out of reach", %{a: a, b: b} do
    {:ok, theirs} = CustomDomains.claim(a, "app.tenant-a.example")

    assert CustomDomains.list(b) == {:ok, []}
    assert CustomDomains.verify(b, theirs.id) == {:error, :not_found}
    assert CustomDomains.remove(b, theirs.id) == {:error, :not_found}
    assert {:ok, [_]} = CustomDomains.list(a)
  end

  test "a role that skips row security is warned about once", %{a: a} do
    put_config(rls: [enabled: true])
    :persistent_term.erase({Dwarpal.Tenant, :role_checked})

    assert capture_log(fn -> Domains.list(a) end) =~ "BYPASSRLS"
    refute capture_log(fn -> Domains.list(a) end) =~ "BYPASSRLS"
  end
end
