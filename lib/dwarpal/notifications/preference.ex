defmodule Dwarpal.Notifications.Preference do
  @moduledoc false
  use Ecto.Schema

  @primary_key false
  schema "dwarpal_notification_preferences" do
    field :user_id, :binary_id, primary_key: true
    field :kind, :string, primary_key: true
    field :email, :boolean
  end
end
