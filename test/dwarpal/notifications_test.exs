defmodule Dwarpal.NotificationsTest do
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers
  import Swoosh.TestAssertions

  alias Dwarpal.{Maintenance, Notifications}
  alias Dwarpal.Notifications.{Delivery, Notification}

  @kinds [
    sla: [name: "SLA", email: true],
    security: [name: "Security", email: true, required: true],
    quiet: [name: "Quiet"]
  ]

  setup :set_swoosh_global

  setup do
    put_config(notifications: [kinds: @kinds, retention_days: 30, oban: Oban])
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "notes-co"})
    %{owner: owner, workspace: workspace, user: confirmed_user_fixture()}
  end

  defmodule OwnHostResolver do
    @behaviour Dwarpal.Workspaces.Resolver

    @impl true
    def resolve(_request, _user), do: :none

    @impl true
    def origin(%{slug: slug}), do: "https://#{slug}.example.com"
  end

  test "a workspace's link goes to its own host when it has one", context do
    %{user: user, workspace: workspace} = context
    put_config(workspace: [resolver: OwnHostResolver])

    assert {:ok, [note]} =
             Notifications.notify(user, :sla, %{
               title: "Overdue",
               path: "/tickets/1",
               workspace: workspace
             })

    assert note.path == "/tickets/1"
    assert Notifications.link(note) == "https://notes-co.example.com/tickets/1"

    assert_receive {:email, %{subject: "Overdue", text_body: body}}, 2_000
    assert body =~ "https://notes-co.example.com/tickets/1"
  end

  test "writes a row per recipient and emails it", %{user: user} do
    assert {:ok, [%{title: "Overdue", kind: "sla"}]} =
             Notifications.notify(user, :sla, %{title: "Overdue", path: "/tickets/1"})

    assert [%{path: "/tickets/1"}] = Notifications.list(user)
    assert Notifications.unread_count(user) == 1
    assert_receive {:email, %{subject: "Overdue"}}, 2_000
  end

  test "a kind without email sends none", %{user: user} do
    Notifications.notify(user, :quiet, %{title: "Hush"})
    refute_receive {:email, _}, 200
  end

  test "rejects an undeclared kind", %{user: user} do
    assert_raise ArgumentError, fn -> Notifications.notify(user, :nope, %{title: "x"}) end
  end

  test "writes the text in each person's language", %{user: user} do
    Notifications.notify(user, :quiet, fn u -> %{title: "For #{u.email}"} end)
    assert [%{title: title}] = Notifications.list(user)
    assert title == "For #{user.email}"
  end

  test "reaches members who hold a permission", %{owner: owner, workspace: workspace, user: user} do
    membership_fixture(workspace, user, ["viewer"])

    {:ok, rows} =
      Notifications.notify({:members, workspace, "members:manage"}, :quiet, %{title: "Join"})

    assert Enum.map(rows, & &1.user_id) == [owner.id]
    assert [%{workspace_id: id}] = Notifications.list(owner, workspace: workspace)
    assert id == workspace.id
  end

  test "reaches operators holding a platform permission", %{user: user} do
    {:ok, admin} = Dwarpal.Platform.grant(user, "platform_admin")

    {:ok, rows} =
      Notifications.notify({:platform, "platform_users:manage"}, :quiet, %{title: "Look"})

    assert Enum.map(rows, & &1.user_id) == [admin.id]
  end

  test "a rolled-back change notifies nobody", %{user: user} do
    TestRepo.transaction(fn ->
      Notifications.notify(user, :sla, %{title: "Never"})
      TestRepo.rollback(:no)
    end)

    assert Notifications.list(user) == []
    refute_receive {:email, _}, 200
  end

  test "emails after the caller's transaction commits", %{user: user} do
    TestRepo.transaction(fn -> Notifications.notify(user, :sla, %{title: "Later"}) end)
    assert_receive {:email, %{subject: "Later"}}, 2_000
  end

  test "nobody can read or change another person's", %{user: user, owner: owner} do
    {:ok, [note]} = Notifications.notify(user, :quiet, %{title: "Mine"})

    assert Notifications.list(owner) == []
    assert Notifications.get(owner, note.id) == nil
    assert Notifications.mark_read(owner, note.id) == {:error, :not_found}
    assert Notifications.mark_read(user, "junk") == {:error, :not_found}
    assert Notifications.mark_all_read(owner) == 0
    assert Notifications.unread_count(user) == 1
  end

  test "marks one and all read, and tells open pages", %{user: user} do
    put_config(pubsub: Dwarpal.NotificationsPubSub)
    start_supervised!({Phoenix.PubSub, name: Dwarpal.NotificationsPubSub})
    Notifications.subscribe(user.id)

    {:ok, [first]} = Notifications.notify(user, :quiet, %{title: "One"})
    Notifications.notify(user, :quiet, %{title: "Two"})
    assert_receive {:dwarpal, :notifications_changed, %{user_id: _}}

    assert Notifications.mark_read(user, first.id) == :ok
    assert Notifications.mark_read(user, first.id) == :ok
    assert Notifications.unread_count(user) == 1
    assert Notifications.mark_all_read(user) == 1
  end

  test "a person can switch email off, except for a required kind", %{user: user} do
    assert Notifications.email?(user, :sla)
    assert Notifications.set_email(user, :sla, false) == :ok
    refute Notifications.email?(user, :sla)

    Notifications.notify(user, :sla, %{title: "Silent"})
    refute_receive {:email, _}, 200

    assert Notifications.set_email(user, :security, false) == {:error, :required}
    assert Notifications.set_email(user, :quiet, true) == {:error, :no_email}
    assert Notifications.email?(user, :security)
  end

  test "maintenance deletes old read notifications only", %{user: user} do
    {:ok, [old]} = Notifications.notify(user, :quiet, %{title: "Old"})
    Notifications.notify(user, :quiet, %{title: "Unread"})
    past = DateTime.utc_now(:second) |> DateTime.add(-40 * 86_400, :second)
    TestRepo.update_all(from(n in Notification, where: n.id == ^old.id), set: [read_at: past])

    assert Maintenance.run().notifications == {:ok, 1}
    assert [%{title: "Unread"}] = Notifications.list(user)
  end

  test "the email job sends one, and ignores one that is gone", %{user: user} do
    {:ok, [note]} = Notifications.notify(user, :quiet, %{title: "By job"})

    assert Notifications.EmailWorker.perform(%Oban.Job{args: %{"id" => note.id}}) == :ok
    assert_receive {:email, %{subject: "By job"}}, 2_000
    assert Delivery.email(Ecto.UUID.generate()) == :ok
  end

  test "a bad kind in config stops boot" do
    assert_raise ArgumentError, ~r/:notifications/, fn ->
      Dwarpal.Config.validate!(repo: MyApp.Repo, notifications: [kinds: [x: [colour: 1]]])
    end
  end
end
