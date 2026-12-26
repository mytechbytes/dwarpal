defmodule Guestbook.Entries.Entry do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}

  schema "entries" do
    field :body, :string
    belongs_to :user, Dwarpal.Accounts.User, type: :binary_id

    timestamps(type: :utc_datetime_usec)
  end

  def changeset(entry, attrs) do
    entry
    |> cast(attrs, [:body])
    |> validate_required([:body])
    |> validate_length(:body, max: 500)
  end
end
