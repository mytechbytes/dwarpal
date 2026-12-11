defmodule Dwarpal.Apps.NotEnabledError do
  @moduledoc """
  Raised by the app guards when a workspace has the app switched off (AP-02).
  Phoenix turns it into a 403 page. Show a clear message by reading `:reason`
  in your error view; it carries the app's `:name`.
  """
  defexception [:app, :name, plug_status: 403]

  @impl true
  def message(%{name: name}), do: "the #{name} app is not enabled for this workspace"
end
