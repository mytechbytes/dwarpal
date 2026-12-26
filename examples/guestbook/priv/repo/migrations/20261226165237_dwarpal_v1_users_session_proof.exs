defmodule Guestbook.Repo.Migrations.DwarpalV1UsersSessionProof do
  use Ecto.Migration

  # When a session's person last proved who they are (SE-12), and the workspace
  # whose SSO signed them in (SE-08). Older sessions count from their sign-in.
  def change do
    alter table(:dwarpal_user_tokens) do
      add :authenticated_at, :utc_datetime
      add :sso_workspace_id, :uuid
    end
  end
end
