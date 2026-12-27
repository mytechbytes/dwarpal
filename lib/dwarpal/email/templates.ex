defmodule Dwarpal.Email.Templates do
  @moduledoc """
  The wording of the emails Dwarpal sends (HI-03). Replace the default by
  setting `config :dwarpal, email: [templates: MyApp.Emails]` to a module that
  implements this behaviour. Copy `Dwarpal.Email.Default` as a starting point,
  or run `mix dwarpal.gen.ui` to get a copy in your app.

  `render/2` returns the subject and the plain-text body, and may add an HTML
  body as a third element.

  ## Kinds and assigns

  Every `assigns` map holds `:email` (the address the message is sent to: for
  `:change_email_instructions` that is the new address), `:locale` (the
  recipient's locale, such as `"hi-IN"`) and `:url` where the email has a link.

  | Kind | Other assigns |
  | --- | --- |
  | `:confirmation` | `:name` |
  | `:magic_link` | `:name` |
  | `:reset_password` | `:name` |
  | `:change_email_instructions` | `:name` |
  | `:change_email_notice` | `:name`, `:new_email` |
  | `:invitation` | `:workspace` (name), `:inviter` (name or `nil`), `:expires_at` |
  | `:lockout` | `:name`, `:minutes` |
  | `:new_device` | `:name`, `:device` (like `"Chrome on macOS"`, or `nil`), `:ip` (or `nil`) |
  | `:password_changed` | `:name` |
  | `:notification` | `:title`, `:body`, `:url` |
  | `:reauth` | `:name`, `:url` |

  `:new_device` and `:password_changed` are the opt-in security notices (SE-04);
  they have no `:url`.
  """

  @type kind ::
          :confirmation
          | :magic_link
          | :reset_password
          | :change_email_instructions
          | :change_email_notice
          | :invitation
          | :lockout
          | :new_device
          | :password_changed
          | :notification
          | :reauth

  @kinds ~w(confirmation magic_link reset_password change_email_instructions
            change_email_notice invitation lockout new_device password_changed
            notification reauth)a

  @doc "Every kind of email."
  @spec kinds() :: [kind()]
  def kinds, do: @kinds

  @doc """
  `{subject, text, html}` of one kind with made-up details, in `locale`, from
  the configured templates. `html` is `nil` for a text-only message.
  """
  @spec preview(kind(), String.t() | nil) :: {String.t(), String.t(), String.t() | nil}
  def preview(kind, locale \\ nil) when kind in @kinds do
    Dwarpal.Accounts.UserNotifier.compose(kind, Map.put(sample(), :locale, locale))
  end

  @doc false
  def sample do
    %{
      name: "Asha",
      email: "asha@example.com",
      new_email: "asha.rao@example.com",
      url: "https://example.com/example-link",
      workspace: "Example Traders",
      inviter: "Ravi Kumar",
      expires_at: DateTime.add(DateTime.utc_now(:second), 7, :day),
      minutes: 15,
      device: "Chrome on macOS",
      ip: "203.0.113.7",
      title: "Ticket 12 is overdue",
      body: "It was due yesterday."
    }
  end

  @callback render(kind(), assigns :: map()) ::
              {subject :: String.t(), text :: String.t()}
              | {subject :: String.t(), text :: String.t(), html :: String.t()}
end
