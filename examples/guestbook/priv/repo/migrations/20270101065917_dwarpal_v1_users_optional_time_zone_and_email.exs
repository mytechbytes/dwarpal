defmodule Guestbook.Repo.Migrations.DwarpalV1UsersOptionalTimeZoneAndEmail do
  use Ecto.Migration

  # No time zone now means "follow the workspace", and a person added by an
  # admin who cannot sign in has no email. Their address, if any, is a contact
  # detail: it is not unique and nobody can sign in with it.
  def up do
    alter table(:dwarpal_users) do
      modify :time_zone, :string, null: true
      modify :email, :citext, null: true
      add :contact_email, :citext
    end

    flush()

    # Whoever still has the app's default never chose a zone.
    default = Application.get_env(:dwarpal, :profile, [])[:default_time_zone] || "Etc/UTC"

    repo().query!("UPDATE dwarpal_users SET time_zone = NULL WHERE time_zone = $1", [default])
  end

  def down do
    default = Application.get_env(:dwarpal, :profile, [])[:default_time_zone] || "Etc/UTC"

    repo().query!("UPDATE dwarpal_users SET time_zone = $1 WHERE time_zone IS NULL", [default])

    alter table(:dwarpal_users) do
      remove :contact_email
      modify :time_zone, :string, null: false
    end
  end
end
