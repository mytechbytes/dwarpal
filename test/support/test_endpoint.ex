defmodule Dwarpal.TestEndpoint do
  @moduledoc false
  # Stands in for a Phoenix endpoint: records broadcasts in the caller.
  def broadcast(topic, event, payload) do
    send(self(), {:broadcast, topic, event, payload})
    :ok
  end
end
