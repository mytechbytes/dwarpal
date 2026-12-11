defmodule Dwarpal.Gettext do
  @moduledoc """
  Translations for what Dwarpal itself writes: the emails. English (`en`) and
  Hindi (`hi`) ship in `priv/gettext`. The screens you generate use your own
  Gettext backend.
  """
  use Gettext.Backend, otp_app: :dwarpal
end
