defmodule Dwarpal.Features.Flag do
  @moduledoc false
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "dwarpal_feature_flags" do
    field :name, :string
    field :workspace_id, :binary_id
    field :enabled, :boolean

    timestamps(type: :utc_datetime)
  end
end
