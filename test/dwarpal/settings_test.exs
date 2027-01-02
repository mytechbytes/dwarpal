defmodule Dwarpal.SettingsTest do
  # Not async: the settings cache and the config are global.
  use Dwarpal.DataCase, async: false

  import Dwarpal.TestHelpers

  alias Dwarpal.Settings
  alias Dwarpal.Settings.Setting

  describe "get/1" do
    test "returns the config default when there is no override" do
      assert Settings.get("audit.store_ip") == Dwarpal.Config.get([:audit, :store_ip])
      assert Settings.get("audit.enabled") == Dwarpal.Config.get([:audit, :enabled])
    end

    test "returns the override once one is set" do
      default = Dwarpal.Config.get([:audit, :store_ip])
      assert {:ok, value} = Settings.put("audit.store_ip", not default)
      assert value == not default
      assert Settings.get("audit.store_ip") == not default
    end

    test "raises for an unknown key" do
      assert_raise ArgumentError, ~r/unknown Dwarpal setting/, fn -> Settings.get("nope") end
    end
  end

  describe "put/1 and delete/1" do
    test "put saves a row and delete falls back to the config default" do
      default = Dwarpal.Config.get([:audit, :store_ip])

      assert {:ok, _} = Settings.put("audit.store_ip", not default)
      assert %Setting{value: %{"v" => stored}} = TestRepo.get(Setting, "audit.store_ip")
      assert stored == not default

      assert {:ok, ^default} = Settings.delete("audit.store_ip")
      assert TestRepo.get(Setting, "audit.store_ip") == nil
      assert Settings.get("audit.store_ip") == default
    end

    test "put is idempotent for the same key (upsert, not a duplicate)" do
      assert {:ok, _} = Settings.put("audit.store_ip", false)
      assert {:ok, _} = Settings.put("audit.store_ip", true)
      assert Settings.get("audit.store_ip") == true
      assert TestRepo.aggregate(from(s in Setting, where: s.key == "audit.store_ip"), :count) == 1
    end
  end

  describe "put/1 validation" do
    test "rejects an unknown key and writes nothing" do
      assert {:error, {:unknown_key, "nope"}} = Settings.put("nope", true)
      assert TestRepo.aggregate(Setting, :count) == 0
    end

    test "rejects a value of the wrong type and writes nothing" do
      assert {:error, {:invalid_value, "audit.store_ip", "yes"}} =
               Settings.put("audit.store_ip", "yes")

      assert TestRepo.get(Setting, "audit.store_ip") == nil
    end
  end

  describe "enabled?/1" do
    test "a feature is on when its flag is on and its required config is present" do
      # Test config sets google enabled with a client id and secret.
      assert Settings.enabled?("sign_in.google")
    end

    test "turning the flag off at runtime disables the feature" do
      assert {:ok, false} = Settings.put("sign_in.google", false)
      refute Settings.enabled?("sign_in.google")
    end

    test "stays off when the required config is missing, even with the flag on" do
      base = Dwarpal.Config.get()
      on_exit(fn -> Dwarpal.Config.load!(base) end)

      base
      |> Keyword.put(:google, [])
      |> put_in([:sign_in, :google], enabled: false)
      |> Dwarpal.Config.load!()

      assert {:ok, true} = Settings.put("sign_in.google", true)
      refute Settings.enabled?("sign_in.google")
    end
  end

  describe "all/0" do
    test "returns the effective value of every overridable key" do
      all = Settings.all()
      assert Enum.sort(Map.keys(all)) == Settings.keys()
      assert all["audit.store_ip"] == Dwarpal.Config.get([:audit, :store_ip])

      assert {:ok, _} = Settings.put("audit.store_ip", false)
      assert Settings.all()["audit.store_ip"] == false
    end
  end

  describe "describe/0" do
    test "reports the value, the default and whether a key is overridden" do
      assert Enum.map(Settings.describe(), & &1.key) == Settings.keys()

      row = Enum.find(Settings.describe(), &(&1.key == "audit.store_ip"))
      refute row.overridden?
      assert row.value == row.default
      assert row.default == Dwarpal.Config.get([:audit, :store_ip])

      assert {:ok, _} = Settings.put("audit.store_ip", false)
      row = Enum.find(Settings.describe(), &(&1.key == "audit.store_ip"))
      assert row.overridden?
      assert row.value == false
      assert row.default == Dwarpal.Config.get([:audit, :store_ip])
    end
  end

  describe "reload/0" do
    test "picks up a change written straight to the database" do
      # Prime the cache so it holds the default and does not see later writes.
      assert Settings.get("audit.store_ip") == Dwarpal.Config.get([:audit, :store_ip])

      now = DateTime.utc_now() |> DateTime.truncate(:second)

      TestRepo.insert!(%Setting{
        key: "audit.store_ip",
        value: %{"v" => false},
        inserted_at: now,
        updated_at: now
      })

      # The cache has not seen the direct insert yet.
      assert Settings.get("audit.store_ip") == Dwarpal.Config.get([:audit, :store_ip])

      # A reload makes it visible.
      Settings.reload()
      assert Settings.get("audit.store_ip") == false
    end
  end

  describe "Dwarpal.Settings.Cache" do
    test "reloads the cache when it receives a settings-changed message" do
      assert Settings.get("audit.store_ip") == Dwarpal.Config.get([:audit, :store_ip])

      now = DateTime.utc_now() |> DateTime.truncate(:second)

      TestRepo.insert!(%Setting{
        key: "audit.store_ip",
        value: %{"v" => false},
        inserted_at: now,
        updated_at: now
      })

      send(Dwarpal.Settings.Cache, {:dwarpal, :settings_changed})
      # A synchronous call flushes the mailbox, so the reload has run.
      :sys.get_state(Dwarpal.Settings.Cache)

      assert Settings.get("audit.store_ip") == false
    end

    test "ignores an unrelated message" do
      send(Dwarpal.Settings.Cache, :something_unrelated)
      assert %{} = :sys.get_state(Dwarpal.Settings.Cache)
    end
  end

  describe "per-workspace overrides (CF-10)" do
    setup do
      owner = confirmed_user_fixture()
      workspace = workspace_fixture(owner, %{slug: "cf10-co"})
      %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
    end

    test "the invitation cap and the social links are workspace-overridable" do
      assert Settings.workspace_keys() ==
               ~w(invitations.max_bulk_rows social.facebook social.github social.instagram
                  social.linkedin social.x social.youtube)

      assert Settings.workspace_overridable?("invitations.max_bulk_rows")
      refute Settings.workspace_overridable?("audit.store_ip")
    end

    test "get/2 falls back to the global value until the workspace overrides it", %{
      scope: scope
    } do
      global = Settings.get("invitations.max_bulk_rows")
      assert Settings.get("invitations.max_bulk_rows", scope) == global

      assert {:ok, 500} = Settings.put(scope, "invitations.max_bulk_rows", 500)
      assert Settings.get("invitations.max_bulk_rows", scope) == 500
      # The global value is untouched.
      assert Settings.get("invitations.max_bulk_rows") == global
    end

    test "delete/2 reverts to the global value", %{scope: scope} do
      global = Settings.get("invitations.max_bulk_rows")
      {:ok, _} = Settings.put(scope, "invitations.max_bulk_rows", 7)
      assert {:ok, ^global} = Settings.delete(scope, "invitations.max_bulk_rows")
      assert Settings.get("invitations.max_bulk_rows", scope) == global
    end

    test "one workspace's override does not leak to another", %{scope: scope} do
      other_owner = confirmed_user_fixture()
      other = workspace_fixture(other_owner, %{slug: "cf10-other"})
      other_scope = workspace_scope(other_owner, other)

      {:ok, _} = Settings.put(scope, "invitations.max_bulk_rows", 999)

      assert Settings.get("invitations.max_bulk_rows", other_scope) ==
               Settings.get("invitations.max_bulk_rows")
    end

    test "refuses a non-overridable key, an unknown key and a bad value", %{scope: scope} do
      assert {:error, :not_overridable} = Settings.put(scope, "audit.store_ip", true)
      assert {:error, {:unknown_key, "nope"}} = Settings.put(scope, "nope", 1)

      assert {:error, {:invalid_value, _, _}} =
               Settings.put(scope, "invitations.max_bulk_rows", 0)
    end

    test "needs settings:edit", %{workspace: workspace} do
      viewer = confirmed_user_fixture()
      membership_fixture(workspace, viewer, ["viewer"])
      scope = workspace_scope(viewer, workspace)

      assert {:error, :forbidden} = Settings.put(scope, "invitations.max_bulk_rows", 10)
      assert {:error, :forbidden} = Settings.delete(scope, "invitations.max_bulk_rows")
    end

    test "describe/1 reports the effective value and whether it is overridden", %{scope: scope} do
      global = Settings.get("invitations.max_bulk_rows")

      cap = fn ->
        Enum.find(Settings.describe(scope), &(&1.key == "invitations.max_bulk_rows"))
      end

      assert %{value: ^global, overridden?: false} = cap.()

      {:ok, _} = Settings.put(scope, "invitations.max_bulk_rows", 42)

      assert %{value: 42, default: ^global, overridden?: true} = cap.()
    end

    test "get/2 with a workspaceless scope reads the global value" do
      user = confirmed_user_fixture()
      global = Settings.get("invitations.max_bulk_rows")
      assert Settings.get("invitations.max_bulk_rows", %Dwarpal.Scope{user: user}) == global
    end
  end
end
