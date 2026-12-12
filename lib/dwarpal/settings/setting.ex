defmodule Dwarpal.Settings.Setting do
  @moduledoc "One row of the runtime settings store. See `Dwarpal.Settings`."
  use Ecto.Schema

  @primary_key false
  @type t :: %__MODULE__{}

  schema "dwarpal_settings" do
    field :key, :string, primary_key: true
    # The value is wrapped as `%{"v" => value}` so a scalar stores in jsonb.
    field :value, :map

    timestamps(type: :utc_datetime)
  end
end
