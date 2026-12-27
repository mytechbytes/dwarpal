# The pieces that let an app delete its own switches, trial, inbox, API key and
# settings code.
defmodule Dwarpal.AppReplacementsTest do
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers
  import Phoenix.LiveViewTest, only: [render_component: 2]
  import Swoosh.TestAssertions

  alias Dwarpal.{Admin, ApiKeys, Features, Notifications, Plans, Roles, Scope, Settings}

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "swap-co"})
    {:ok, admin} = Dwarpal.Platform.grant(confirmed_user_fixture(), "platform_admin")

    %{
      owner: owner,
      workspace: workspace,
      scope: workspace_scope(owner, workspace),
      admin: Scope.for_user(admin)
    }
  end

  defp in_days(days), do: DateTime.add(DateTime.utc_now(:second), days * 86_400)

  def label(text), do: "translated " <> text
  def ticket_path(note, workspace), do: "/w/#{workspace.slug}/tickets/#{note.data["id"]}"

  describe "feature switches" do
    setup do
      put_config(
        features: [
          quotes: [name: {__MODULE__, :label, ["quotes"]}, description: "Quoting."]
        ]
      )

      Features.reset()
      on_exit(&Features.reset/0)
    end

    test "a name may be built when it is shown" do
      assert Features.name(:quotes) == "translated quotes"
      assert Features.description(:quotes) == "Quoting."
    end

    test "require_feature redirects with a message when asked to" do
      conn =
        Plug.Test.conn(:get, "/quotes")
        |> Plug.Test.init_test_session(%{})
        |> Features.require_feature({:quotes, redirect: "/", message: "Quotes are off."})

      assert conn.halted
      assert Plug.Conn.get_resp_header(conn, "location") == ["/"]
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "Quotes are off."

      assert_raise Dwarpal.Workspaces.NotFoundError, fn ->
        Features.require_feature(Plug.Test.conn(:get, "/quotes"), :quotes)
      end
    end

    test "the live hook redirects too" do
      socket = %Phoenix.LiveView.Socket{
        assigns: %{__changed__: %{}, flash: %{}},
        private: %{live_temp: %{}}
      }

      assert {:halt, socket} =
               Dwarpal.Auth.LiveHooks.on_mount(
                 {:require_feature, {:quotes, redirect: "/"}},
                 %{},
                 %{},
                 socket
               )

      assert {:redirect, %{to: "/"}} = socket.redirected
    end

    test "a workspace switch may need a different permission", ctx do
      put_config(
        platform_roles: [support: ["platform_workspaces:manage"]],
        feature_workspace_permission: "platform_workspaces:manage"
      )

      {:ok, user} = Dwarpal.Platform.grant(confirmed_user_fixture(), "support")
      support = Scope.for_user(user)

      assert Features.put(support, :quotes, true, workspace: ctx.workspace) == :ok
      assert Features.put(support, :quotes, true) == {:error, :forbidden}
    end

    test "switches can be imported", ctx do
      :ok = Features.import_switch(:quotes, true, workspace: ctx.workspace)

      assert Features.enabled?(:quotes, ctx.workspace)
      refute Features.enabled?(:quotes)
    end
  end

  describe "plans" do
    test "switched off, nothing is a trial and operators cannot change plans", ctx do
      assert :ok = Plans.start_trial(ctx.workspace, in_days(14))
      put_config(plans: [enabled: false, trial: {14, :day}])

      assert Plans.status(ctx.workspace).status == :active
      assert Plans.writable?(ctx.workspace)

      assert Admin.change_plan(ctx.admin, ctx.workspace.id, :expire) == {:error, :disabled}

      assert render_component(&Dwarpal.Components.plan_status_banner/1, workspace: ctx.workspace) ==
               ""
    end

    test "an extension has a limit", ctx do
      put_config(plans: [max_extension_days: 30])

      assert Admin.change_plan(ctx.admin, ctx.workspace.id, {:extend_trial, 31}) ==
               {:error, :too_many_days}

      assert Admin.change_plan(ctx.admin, ctx.workspace.id, {:extend_trial, 30}) == :ok
    end

    test "the banner shows the days left", ctx do
      assert :ok = Plans.start_trial(ctx.workspace, in_days(14))

      html =
        render_component(&Dwarpal.Components.plan_status_banner/1, workspace: ctx.workspace)

      assert html =~ "Days left on your trial: 14"
    end
  end

  describe "notifications" do
    setup do
      put_config(
        notifications: [
          kinds: [ticket: [name: "Tickets", path: {__MODULE__, :ticket_path, []}]]
        ]
      )

      :ok
    end

    test "a built link follows the workspace's address", ctx do
      {:ok, _} =
        Notifications.notify(ctx.owner, :ticket, %{
          title: "Overdue",
          data: %{id: 7},
          workspace: ctx.workspace
        })

      assert [%{path: "/w/swap-co/tickets/7"} = note] = Notifications.list(ctx.owner)
      assert Notifications.get(ctx.owner, note.id).path == "/w/swap-co/tickets/7"

      ctx.workspace |> Ecto.Changeset.change(slug: "moved-co") |> Dwarpal.TestRepo.update!()

      assert [%{path: "/w/moved-co/tickets/7"}] = Notifications.list(ctx.owner)
    end

    test "imported notifications keep their times and email nobody", ctx do
      at = ~U[2025-01-02 03:04:05Z]

      {:ok, _} =
        Notifications.import_notification(ctx.owner, :ticket, %{
          title: "Old",
          workspace: ctx.workspace,
          data: %{id: 1},
          inserted_at: at,
          read_at: at
        })

      assert [%{title: "Old", read_at: ^at, inserted_at: inserted_at}] =
               Notifications.list(ctx.owner, workspace: ctx.workspace)

      assert DateTime.compare(inserted_at, at) == :eq
      assert_no_email_sent()
    end
  end

  describe "API keys" do
    setup do
      put_config(
        encryption_key: Base.encode64(:crypto.strong_rand_bytes(32)),
        api_keys: [scopes: ["inquiry:create", "inquiry:read"], modes: [:bearer]]
      )

      :ok
    end

    test "authenticate leaves the answer to the app", %{scope: scope} do
      {:ok, key, secret} =
        ApiKeys.create(scope, %{name: "Site", mode: "bearer", scopes: ["inquiry:create"]})

      conn =
        Plug.Test.conn(:post, "/", "")
        |> Plug.Conn.put_req_header("authorization", "Bearer " <> secret)

      assert {:ok, %Plug.Conn{state: :unset}, found, workspace} = ApiKeys.authenticate(conn)
      assert found.id == key.id
      assert Dwarpal.can?(ApiKeys.scope(found, workspace), "inquiry:create")
      assert ApiKeys.authenticate(Plug.Test.conn(:post, "/", "")) == {:error, :unauthorized}
    end

    test "update renames a key and changes its scopes", %{scope: scope} do
      {:ok, key, _} =
        ApiKeys.create(scope, %{name: "Site", mode: "bearer", scopes: ["inquiry:create"]})

      assert {:ok, %{name: "Web", scopes: ["inquiry:read"]}} =
               ApiKeys.update(scope, key.id, %{name: "Web", scopes: ["inquiry:read"]})

      assert {:error, %Ecto.Changeset{}} =
               ApiKeys.update(scope, key.id, %{scopes: ["members:remove"]})

      assert ApiKeys.update(scope, Ecto.UUID.generate(), %{name: "x"}) == {:error, :not_found}
    end
  end

  describe "app-defined settings" do
    setup do
      put_config(
        settings: [
          "site.announcement": [type: :string, max: 10],
          "site.help_url": [type: :url, default: "https://example.com/help"]
        ]
      )

      Settings.reset()
      on_exit(&Settings.reset/0)
    end

    test "are stored and checked like Dwarpal's own" do
      assert "site.announcement" in Settings.keys()
      assert Settings.get("site.announcement") == nil
      assert Settings.get("site.help_url") == "https://example.com/help"

      assert {:ok, _} = Settings.put("site.announcement", "Hello")
      assert Settings.get("site.announcement") == "Hello"
      assert {:error, {:invalid_value, _, _}} = Settings.put("site.announcement", "far too long!")

      for bad <- ["javascript:alert(1)", "example.com", "https://"] do
        assert {:error, _} = Settings.put("site.help_url", bad)
      end

      assert Settings.delete("site.help_url") == {:ok, "https://example.com/help"}
    end

    test "custom roles can be switched on at run time" do
      refute Roles.allow_custom?()
      {:ok, true} = Settings.put("custom_roles.enabled", true)
      assert Roles.allow_custom?()
    end
  end

  defmodule OldTemplates do
    def render(:confirmation, _assigns), do: {"Confirm", "Body"}
  end

  test "a templates module without a new kind falls back to the built-in wording", ctx do
    put_config(email: [templates: OldTemplates])

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        {:ok, _} = Dwarpal.Accounts.UserNotifier.deliver_password_changed_notice(ctx.owner)
      end)

    assert log =~ "no wording for :password_changed"
    assert_email_sent(to: ctx.owner.email)
  end
end
