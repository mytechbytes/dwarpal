defmodule Dwarpal.Email.Hook do
  @moduledoc """
  Changes every email Dwarpal builds before it is handed to the mailer: add
  headers, a `Reply-To`, a tracking tag, or wrap the body in your own layout.

      defmodule MyApp.MailHeaders do
        @behaviour Dwarpal.Email.Hook

        @impl true
        def prepare(email, _kind, _assigns) do
          email
          |> Swoosh.Email.header("Auto-Submitted", "auto-generated")
          |> Swoosh.Email.reply_to("help@example.com")
        end
      end

      config :dwarpal, email: [hook: MyApp.MailHeaders]

  `kind` is one of the kinds in `Dwarpal.Email.Templates`, and `assigns` has
  what the template was given (`:url`, `:name`, `:locale`, ...). Return a
  `Swoosh.Email`. If you need to change delivery itself, give `config :dwarpal,
  mailer:` a module of your own that calls the real one.
  """

  @callback prepare(Swoosh.Email.t(), kind :: atom(), assigns :: map()) :: Swoosh.Email.t()
end
