defmodule Dwarpal.WebhooksTest do
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Maintenance, Notifications, Webhooks}
  alias Dwarpal.Webhooks.{Address, Delivery, Endpoint}

  @url "https://93.184.216.34/hook"

  defmodule ObanTables do
    use Ecto.Migration

    def up, do: Oban.Migrations.up()
  end

  setup {Swoosh.TestAssertions, :set_swoosh_global}

  setup do
    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "hook-co"})
    configure()
    %{owner: owner, workspace: workspace, scope: workspace_scope(owner, workspace)}
  end

  defp configure(extra \\ []) do
    test = self()

    receiver = fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:request, Map.new(conn.req_headers), body})
      Plug.Conn.send_resp(conn, Process.get(:answer, 200), "")
    end

    put_config(
      encryption_key: Process.get(:key) || key(),
      webhooks:
        Keyword.merge(
          [events: ["invoice.sent"], oban: false, req_options: [plug: receiver]],
          extra
        )
    )
  end

  defp key do
    key = Base.encode64(:crypto.strong_rand_bytes(32))
    Process.put(:key, key)
    key
  end

  defp endpoint(scope, events \\ ["invoice.sent"]) do
    {:ok, endpoint, secret} = Webhooks.create_endpoint(scope, %{url: @url, events: events})
    {endpoint, secret}
  end

  defp delivery(endpoint),
    do: TestRepo.get_by!(Delivery, endpoint_id: endpoint.id)

  test "is off until events are declared", %{scope: scope} do
    put_config(webhooks: [events: []])
    refute Webhooks.enabled?()
    assert Webhooks.emit(scope, "anything", %{}) == {:ok, 0}
  end

  test "stores the secret encrypted and sends a signed request", %{scope: scope} do
    {endpoint, secret} = endpoint(scope)
    assert "whsec_" <> _ = secret
    refute TestRepo.get!(Endpoint, endpoint.id).secret == secret

    assert Webhooks.emit(scope, "invoice.sent", %{"invoice_id" => 7}) == {:ok, 1}
    %{id: id} = delivery(endpoint)
    assert Webhooks.deliver(id) == :ok

    assert_receive {:request, headers, body}
    timestamp = String.to_integer(headers["x-dwarpal-timestamp"])
    assert headers["x-dwarpal-signature"] == Webhooks.sign(secret, timestamp, body)
    assert headers["x-dwarpal-delivery"] == id

    assert Jason.decode!(body) == %{
             "invoice_id" => 7,
             "event" => "invoice.sent",
             "delivery_id" => id
           }

    assert %{status: "delivered", attempts: 1, response_status: 200} = delivery(endpoint)
  end

  test "keeps a PrathamDesk receiver working with a header prefix", %{scope: scope} do
    configure(header_prefix: "x-pratham")
    {endpoint, _} = endpoint(scope)
    Webhooks.emit(scope, "invoice.sent", %{})
    Webhooks.deliver(delivery(endpoint).id)

    assert_receive {:request, %{"x-pratham-signature" => "sha256=" <> _}, _}
  end

  test "nothing is queued if the caller rolls back", %{scope: scope} do
    {endpoint, _} = endpoint(scope)

    TestRepo.transaction(fn ->
      Webhooks.emit(scope, "invoice.sent", %{})
      TestRepo.rollback(:no)
    end)

    assert TestRepo.get_by(Delivery, endpoint_id: endpoint.id) == nil
  end

  test "only declared events and public https addresses are accepted", %{scope: scope} do
    assert_raise ArgumentError, fn -> Webhooks.emit(scope, "other.event", %{}) end

    for url <- [
          "http://93.184.216.34",
          "https://127.0.0.1",
          "https://[::1]",
          "https://localhost",
          "https://user@93.184.216.34",
          "ftp://x.example"
        ] do
      assert {:error, %Ecto.Changeset{}} =
               Webhooks.create_endpoint(scope, %{url: url, events: ["invoice.sent"]})
    end

    assert {:error, _} = Webhooks.create_endpoint(scope, %{url: @url, events: []})
    assert {:error, _} = Webhooks.create_endpoint(scope, %{url: @url, events: ["nope"]})
  end

  test "private, tunnelled and reserved addresses are not public" do
    for ip <- [
          {10, 0, 0, 1},
          {100, 64, 0, 1},
          {169, 254, 169, 254},
          {192, 168, 1, 1},
          {0, 0, 0, 0, 0, 0xFFFF, 0x7F00, 1},
          {0xFD00, 0, 0, 0, 0, 0, 0, 1},
          {0x2002, 0x7F00, 1, 0, 0, 0, 0, 0},
          {0x64, 0xFF9B, 0, 0, 0, 0, 0x7F00, 1}
        ] do
      refute Address.public?(ip), inspect(ip)
    end

    assert Address.public?({93, 184, 216, 34})
    assert Address.public?({0x2606, 0x4700, 0, 0, 0, 0, 0, 1})
  end

  test "failures are retried, then count against the endpoint", %{scope: scope, owner: owner} do
    configure(disable_after: 2)
    {endpoint, _} = endpoint(scope)
    Process.put(:answer, 302)

    Webhooks.emit(scope, "invoice.sent", %{})
    %{id: id} = delivery(endpoint)

    assert {:error, "receiver answered 302"} = Webhooks.deliver(id)
    assert %{status: "pending", attempts: 1} = delivery(endpoint)
    assert TestRepo.get!(Endpoint, endpoint.id).failures == 0

    Webhooks.deliver(id, final: true)
    assert %{status: "failed", attempts: 2} = delivery(endpoint)
    Webhooks.deliver(id, final: true)

    refute TestRepo.get!(Endpoint, endpoint.id).enabled
    assert_receive {:email, %{subject: "A webhook was switched off"}}, 2_000
    assert [%{kind: "webhook_disabled"}] = Notifications.list(owner)
    assert {:cancel, _} = Webhooks.deliver(id)

    assert {:ok, %{enabled: true, failures: 0}} =
             Webhooks.update_endpoint(scope, endpoint.id, %{enabled: true})
  end

  test "admins test, resend and rotate", %{scope: scope} do
    {endpoint, old} = endpoint(scope)

    assert {:ok, %{event: "webhook.test", id: id}} = Webhooks.send_test(scope, endpoint.id)
    assert Webhooks.deliver(id) == :ok
    assert Webhooks.resend(scope, id) == :ok
    assert [%{id: ^id, status: "pending"}] = Webhooks.list_deliveries(scope, endpoint.id)
    assert Webhooks.resend(scope, "junk") == {:error, :not_found}

    {:ok, new} = Webhooks.rotate_secret(scope, endpoint.id)
    assert_receive {:request, _, _}
    Webhooks.deliver(id)
    assert_receive {:request, headers, body}
    timestamp = String.to_integer(headers["x-dwarpal-timestamp"])
    assert headers["x-dwarpal-signature"] == Webhooks.sign(old, timestamp, body)
    assert headers["x-dwarpal-signature-next"] == Webhooks.sign(new, timestamp, body)

    TestRepo.query!(
      "UPDATE dwarpal_webhook_endpoints SET previous_secret_until = now() - interval '1 minute'"
    )

    Webhooks.deliver(id)
    assert_receive {:request, headers, body}
    timestamp = String.to_integer(headers["x-dwarpal-timestamp"])
    assert headers["x-dwarpal-signature"] == Webhooks.sign(new, timestamp, body)
    refute headers["x-dwarpal-signature-next"]

    assert Webhooks.delete_endpoint(scope, endpoint.id) == :ok
    assert Webhooks.list_endpoints(scope) == []
  end

  test "another workspace cannot read or touch them", %{scope: scope} do
    {endpoint, _} = endpoint(scope)
    other = confirmed_user_fixture()
    theirs = workspace_scope(other, workspace_fixture(other, %{slug: "other-co"}))

    assert Webhooks.list_endpoints(theirs) == []
    assert Webhooks.list_deliveries(theirs, endpoint.id) == []
    assert Webhooks.send_test(theirs, endpoint.id) == {:error, :not_found}
    assert Webhooks.delete_endpoint(theirs, endpoint.id) == {:error, :not_found}

    assert Webhooks.create_endpoint(%{scope | permissions: MapSet.new()}, %{}) ==
             {:error, :forbidden}
  end

  test "Dwarpal's own events carry ids only", %{scope: scope, workspace: workspace} do
    {endpoint, _} = endpoint(scope, ["member.joined"])
    user = confirmed_user_fixture()

    Dwarpal.Callbacks.notify(:member_joined, [workspace, user])

    assert delivery(endpoint).payload == %{"user_id" => user.id, "workspace_id" => workspace.id}
  end

  test "maintenance drops old deliveries", %{scope: scope} do
    {endpoint, _} = endpoint(scope)
    Webhooks.emit(scope, "invoice.sent", %{})

    TestRepo.query!(
      "UPDATE dwarpal_webhook_deliveries SET inserted_at = now() - interval '40 days'"
    )

    assert Maintenance.run().webhooks == {:ok, 1}
    assert TestRepo.get_by(Delivery, endpoint_id: endpoint.id) == nil
  end

  test "Oban runs the delivery, and the last attempt is final", %{scope: scope} do
    # Created inside this test's transaction, so it goes away with it.
    Ecto.Migrator.up(TestRepo, 99_999_999_999_999, ObanTables, log: false, migration_lock: false)
    start_supervised!({Oban, repo: TestRepo, testing: :inline})
    configure(oban: Oban)
    {endpoint, _} = endpoint(scope)

    assert Webhooks.emit(scope, "invoice.sent", %{}) == {:ok, 1}
    assert_receive {:request, _, _}
    assert %{status: "delivered", id: id} = delivery(endpoint)

    Process.put(:answer, 500)
    job = %Oban.Job{args: %{"id" => id}, attempt: 8, max_attempts: 8}
    assert {:error, _} = Webhooks.Worker.perform(job)
    assert %{status: "failed"} = delivery(endpoint)
  end

  test "boot needs a key" do
    assert_raise ArgumentError, ~r/encryption_key/, fn ->
      Dwarpal.Config.validate!(repo: MyApp.Repo, webhooks: [events: ["a.b"]])
    end
  end
end
