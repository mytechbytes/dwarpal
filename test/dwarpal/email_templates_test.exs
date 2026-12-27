defmodule Dwarpal.EmailTemplatesTest do
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.Accounts
  alias Dwarpal.Accounts.UserNotifier
  alias Dwarpal.Email.Default

  defp assigns(extra \\ %{}),
    do: Map.merge(%{locale: "en-IN", name: "Asha", url: "https://x.test/t"}, extra)

  # Records the assigns it was given.
  defmodule Recording do
    @behaviour Dwarpal.Email.Templates

    @impl true
    def render(kind, assigns) do
      send(self(), {:assigns, kind, assigns})
      {"Subject", "Body"}
    end
  end

  test "every email's assigns hold the address it is sent to" do
    put_config(email: [templates: Recording])
    user = confirmed_user_fixture()

    UserNotifier.deliver_magic_link_instructions(user, "https://x.test/m")
    assert_received {:assigns, :magic_link, %{email: email}}
    assert email == user.email

    UserNotifier.deliver_change_email_instructions(user, "new@x.test", "https://x.test/c")
    assert_received {:assigns, :change_email_instructions, %{email: "new@x.test"}}

    UserNotifier.deliver_change_email_notice(user, "new@x.test")
    assert_received {:assigns, :change_email_notice, %{email: old, new_email: "new@x.test"}}
    assert old == user.email

    UserNotifier.deliver_lockout_notice(user, 15)
    assert_received {:assigns, :lockout, %{email: ^old}}
  end

  test "every kind renders in English with its link" do
    for kind <- [:confirmation, :magic_link, :reset_password, :change_email_instructions] do
      {subject, text} = Default.render(kind, assigns())
      assert subject != ""
      assert text =~ "Hi Asha,"
      assert text =~ "https://x.test/t"
    end

    {subject, text} = Default.render(:change_email_notice, assigns(%{new_email: "new@x.test"}))
    assert subject == "Email change requested"
    assert text =~ "new@x.test"

    {subject, text} = Default.render(:lockout, assigns(%{minutes: 15}))
    assert subject == "Password sign-in paused"
    assert text =~ "15 minutes"

    {subject, text} =
      Default.render(:new_device, assigns(%{device: "Chrome on macOS", ip: "1.2.3.4"}))

    assert subject == "New sign-in to your account"
    assert text =~ "Chrome on macOS"
    assert text =~ "1.2.3.4"

    {subject, text} = Default.render(:password_changed, assigns())
    assert subject == "Your password was changed"
    assert text =~ "Hi Asha,"
  end

  test "new_device leaves out device and IP lines when they are unknown" do
    {_subject, text} = Default.render(:new_device, assigns(%{device: nil, ip: nil}))
    refute text =~ "Device:"
    refute text =~ "IP address:"
  end

  test "every kind renders in Hindi with no English left over" do
    for {kind, extra} <- [
          confirmation: %{},
          magic_link: %{},
          reset_password: %{},
          change_email_instructions: %{},
          change_email_notice: %{new_email: "new@x.test"},
          lockout: %{minutes: 15},
          new_device: %{device: "Chrome on macOS", ip: "1.2.3.4"},
          password_changed: %{}
        ] do
      {subject, text} = Default.render(kind, assigns(Map.put(extra, :locale, "hi-IN")))
      assert subject =~ ~r/\p{Devanagari}/u
      assert text =~ "नमस्ते Asha,"
      refute text =~ "ignore this message"
    end
  end

  test "the invitation names the workspace and who invited, in both languages" do
    base = %{
      url: "https://x.test/i",
      workspace: "Acme",
      inviter: "Asha",
      email: "bo@x.test",
      expires_at: ~U[2026-12-31 10:00:00Z]
    }

    {subject, text} = Default.render(:invitation, Map.put(base, :locale, "en-IN"))
    assert subject == "You are invited to Acme"
    assert text =~ "Asha has invited you to join Acme."
    assert text =~ "31 Dec 2026"

    {subject, text} =
      Default.render(:invitation, base |> Map.put(:inviter, nil) |> Map.put(:locale, "en-IN"))

    assert subject == "You are invited to Acme"
    assert text =~ "invited by the workspace"

    {subject, text} = Default.render(:invitation, Map.put(base, :locale, "hi-IN"))
    assert subject =~ "Acme"
    assert subject =~ ~r/\p{Devanagari}/u
    assert text =~ "Asha ने आपको Acme"
  end

  test "an unknown locale falls back to English" do
    {subject, _} = Default.render(:reset_password, assigns(%{locale: "xx"}))
    assert subject == "Reset your password"
  end

  describe "through the notifier" do
    setup do
      put_config(email: [from: {"Acme", "no-reply@x.test"}])
      :ok
    end

    test "uses the saved locale of the user" do
      user = confirmed_user_fixture()
      {:ok, user} = Accounts.update_user_profile(user, %{locale: "hi-IN"})

      assert {:ok, email} =
               UserNotifier.deliver_reset_password_instructions(user, "https://x.test")

      assert email.subject == "अपना पासवर्ड रीसेट करें"
      assert email.text_body =~ "https://x.test"
      assert email.html_body =~ ~s(<html lang="hi">)
      assert email.html_body =~ ~s(<a href="https://x.test")
      assert email.html_body =~ "लिंक खोलें"
    end

    test "draws the HTML in the brand's colour and logo, with text escaped" do
      put_config(
        email: [from: {"Acme", "no-reply@x.test"}],
        brand: [primary: "#ffd400", logo: "/images/logo.png"],
        site: [name: "Acme <Traders>", support_email: "help@x.test"]
      )

      user = confirmed_user_fixture()

      assert {:ok, email} = UserNotifier.deliver_password_changed_notice(user)
      assert email.html_body =~ "border-top:4px solid #ffd400"
      assert email.html_body =~ ~s(src="https://app.example.com/images/logo.png")
      assert email.html_body =~ "Acme &lt;Traders&gt;"
      assert email.html_body =~ "mailto:help@x.test"
      refute email.html_body =~ "<a href=\"https:"
    end

    test "sends text only when HTML is switched off" do
      put_config(email: [from: {"Acme", "no-reply@x.test"}, html: false])
      user = confirmed_user_fixture()

      assert {:ok, email} = UserNotifier.deliver_magic_link_instructions(user, "https://x.test")
      assert email.html_body == nil
    end

    test "sends the HTML body of a custom templates module" do
      put_config(email: [from: {"Acme", "no-reply@x.test"}, templates: Dwarpal.TestTemplates])
      user = confirmed_user_fixture()

      assert {:ok, email} = UserNotifier.deliver_magic_link_instructions(user, "https://x.test")
      assert email.subject == "Custom subject"
      assert email.text_body == "Custom text https://x.test"
      assert email.html_body == "<p>https://x.test</p>"

      assert {:ok, other} = UserNotifier.deliver_confirmation_instructions(user, "https://x.test")
      assert other.subject == "Confirm your email address"
    end

    test "an invitation without an inviter uses the default language" do
      workspace = %{name: "Acme"}

      assert {:ok, email} =
               UserNotifier.deliver_invitation(
                 "bo@x.test",
                 workspace,
                 nil,
                 "https://x.test/i",
                 ~U[2026-12-31 10:00:00Z]
               )

      assert email.subject == "You are invited to Acme"
    end
  end
end
