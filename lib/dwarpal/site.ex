defmodule Dwarpal.Site do
  @moduledoc """
  What the app says about itself: its name, support address and legal links.
  The defaults are `config :dwarpal, site: [...]`; a platform administrator
  changes them at run time on the General screen.
  """

  @fields [:name, :support_email, :terms_url, :privacy_url]

  @doc "Every detail, `nil` where none is set."
  @spec get() :: %{
          name: String.t() | nil,
          support_email: String.t() | nil,
          terms_url: String.t() | nil,
          privacy_url: String.t() | nil
        }
  def get, do: Map.new(@fields, &{&1, Dwarpal.Settings.get("site.#{&1}")})

  @doc false
  def fields, do: @fields
end
