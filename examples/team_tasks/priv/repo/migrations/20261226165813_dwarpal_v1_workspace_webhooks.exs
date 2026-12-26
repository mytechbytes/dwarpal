defmodule TeamTasks.Repo.Migrations.DwarpalV1WorkspaceWebhooks do
  use Ecto.Migration

  # Outgoing webhooks (WH-01). Secrets are stored encrypted.
  def up do
    create table(:dwarpal_webhook_endpoints, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false
      add :url, :string, size: 2048, null: false
      add :events, {:array, :string}, null: false, default: []
      add :secret, :binary, null: false
      add :previous_secret, :binary
      add :previous_secret_until, :utc_datetime
      add :enabled, :boolean, null: false, default: true
      add :failures, :integer, null: false, default: 0

      timestamps(type: :utc_datetime)
    end

    create index(:dwarpal_webhook_endpoints, [:workspace_id])

    create table(:dwarpal_webhook_deliveries, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :workspace_id, Dwarpal.Migration.workspace_reference(), null: false

      add :endpoint_id,
          references(:dwarpal_webhook_endpoints, type: :uuid, on_delete: :delete_all),
          null: false

      add :event, :string, null: false
      add :payload, :map, null: false
      add :status, :string, null: false, default: "pending"
      add :attempts, :integer, null: false, default: 0
      add :response_status, :integer
      add :error, :string

      timestamps(type: :utc_datetime_usec)
    end

    create index(:dwarpal_webhook_deliveries, [:endpoint_id, :inserted_at])
    create index(:dwarpal_webhook_deliveries, [:inserted_at])

    # Delivery runs in the system context; a request sees its own workspace.
    Dwarpal.Migration.enable_rls(:dwarpal_webhook_endpoints, system: true)
    Dwarpal.Migration.enable_rls(:dwarpal_webhook_deliveries, system: true)
  end

  def down do
    Dwarpal.Migration.disable_rls(:dwarpal_webhook_deliveries)
    Dwarpal.Migration.disable_rls(:dwarpal_webhook_endpoints)
    drop table(:dwarpal_webhook_deliveries)
    drop table(:dwarpal_webhook_endpoints)
  end
end
