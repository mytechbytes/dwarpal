if Code.ensure_loaded?(Oban) do
  defmodule Dwarpal.Notifications.EmailWorker do
    @moduledoc false
    use Oban.Worker, max_attempts: 8

    @impl Oban.Worker
    def perform(%Oban.Job{args: %{"id" => id}}), do: Dwarpal.Notifications.Delivery.email(id)
  end
end
