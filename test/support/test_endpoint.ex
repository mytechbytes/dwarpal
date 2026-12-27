defmodule Dwarpal.TestEndpoint do
  @moduledoc false
  # Stands in for a Phoenix endpoint: records broadcasts in the caller.
  def broadcast(topic, event, payload) do
    send(self(), {:broadcast, topic, event, payload})
    :ok
  end

  # What the package's screens ask an endpoint for when they build an address.
  def url, do: "https://app.example.com"
  def path(path), do: path
end
