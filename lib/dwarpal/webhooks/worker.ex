if Code.ensure_loaded?(Oban) do
  defmodule Dwarpal.Webhooks.Worker do
    @moduledoc """
    Sends one webhook delivery, retrying with back-off up to 8 attempts (WH-05).
    Add a `webhooks` queue to your Oban config.
    """
    use Oban.Worker, queue: :webhooks, max_attempts: 8

    @impl Oban.Worker
    def perform(%Oban.Job{args: %{"id" => id}} = job) do
      Dwarpal.Webhooks.deliver(id, final: job.attempt >= job.max_attempts)
    end

    @doc false
    def enqueue(oban, id), do: Oban.insert!(oban, new(%{"id" => id}))
  end
end
