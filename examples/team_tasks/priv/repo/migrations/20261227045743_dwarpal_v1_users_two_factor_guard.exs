defmodule TeamTasks.Repo.Migrations.DwarpalV1UsersTwoFactorGuard do
  use Ecto.Migration

  # The period of the last authenticator code accepted, so a code works once,
  # and the count of wrong codes, so they cannot be guessed without limit.
  def change do
    alter table(:dwarpal_user_totps) do
      add :last_step, :bigint
      add :failed_attempts, :integer, null: false, default: 0
      add :locked_until, :utc_datetime
    end
  end
end
