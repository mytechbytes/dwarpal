defmodule Dwarpal.TestMailer do
  @moduledoc false
  # Swoosh test adapter without an OTP-app config, so nothing extra appears
  # under :dwarpal (which is validated at boot).
  def deliver(email), do: Swoosh.Adapters.Test.deliver(email, [])
end
