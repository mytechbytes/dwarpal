defmodule Dwarpal.FailingMailer do
  @moduledoc false
  def deliver(_email), do: {:error, :mailer_down}
end
