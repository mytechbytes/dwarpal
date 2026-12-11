defmodule Dwarpal.SignUpTest do
  # Changes the global config.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.Accounts
  alias Dwarpal.Accounts.User

  defp confirm_url(token), do: "https://app.test/confirm/#{token}"
  defp login_url(token), do: "https://app.test/log-in/#{token}"

  defp sign_up(attrs, opts \\ []),
    do:
      Accounts.sign_up(attrs, &confirm_url/1, Keyword.put_new(opts, :login_url_fun, &login_url/1))

  defp sent do
    receive do
      {:email, email} -> email
    after
      0 -> nil
    end
  end

  describe "by default" do
    test "registers the person and sends the verification link" do
      attrs = valid_user_attributes()

      assert {:ok, email} = sign_up(attrs)
      assert email == attrs.email

      user = Accounts.get_user_by_email(attrs.email)
      refute Accounts.confirmed?(user)

      assert %{subject: "Confirm your email address", text_body: text} = sent()
      assert text =~ "https://app.test/confirm/"
    end

    test "an address that is taken is a form error, and nothing is sent" do
      user = user_fixture()

      assert {:error, changeset} = sign_up(valid_user_attributes(%{email: user.email}))
      assert %{email: ["has already been taken"]} = errors_on(changeset)
      assert sent() == nil
    end

    test "a bad password is a form error" do
      assert {:error, changeset} = sign_up(valid_user_attributes(%{password: "short"}))
      assert %{password: [_ | _]} = errors_on(changeset)
    end

    test "works with string keys, as a form sends them" do
      email = unique_user_email()

      assert {:ok, ^email} =
               sign_up(%{"email" => email, "password" => valid_user_password()})
    end

    test "does not need a login_url_fun" do
      assert {:ok, _} = Accounts.sign_up(valid_user_attributes(), &confirm_url/1)
    end
  end

  describe "quiet" do
    setup do
      put_config(sign_in: [registration: [quiet: true]])
    end

    test "a new address is registered as usual" do
      attrs = valid_user_attributes()
      assert {:ok, email} = sign_up(attrs)
      assert email == attrs.email
      assert %User{} = Accounts.get_user_by_email(attrs.email)
      assert %{subject: "Confirm your email address"} = sent()
    end

    test "a verified address gets a sign-in link and its account is left alone" do
      user = confirmed_user_fixture()
      hash = user.hashed_password
      count = TestRepo.aggregate(User, :count)

      assert {:ok, email} =
               sign_up(
                 valid_user_attributes(%{email: user.email, password: "another long one 9"})
               )

      assert email == user.email

      assert %{subject: "Your sign-in link", text_body: text, to: [{_, to}]} = sent()
      assert to == user.email
      assert text =~ "https://app.test/log-in/"

      assert Accounts.get_user!(user.id).hashed_password == hash
      assert TestRepo.aggregate(User, :count) == count
    end

    test "an unverified address gets a new verification link" do
      user = user_fixture()

      assert {:ok, _} = sign_up(valid_user_attributes(%{email: user.email}))
      assert %{subject: "Confirm your email address", text_body: text} = sent()
      assert text =~ "https://app.test/confirm/"
    end

    test "the answer is the same for a new and a known address" do
      user = confirmed_user_fixture()
      known = sign_up(valid_user_attributes(%{email: user.email}))
      new = sign_up(valid_user_attributes())

      assert {:ok, _} = known
      assert {:ok, _} = new
    end

    test "the same address in a different case is the same account" do
      user = confirmed_user_fixture()
      count = TestRepo.aggregate(User, :count)

      assert {:ok, _} = sign_up(valid_user_attributes(%{email: String.upcase(user.email)}))
      assert TestRepo.aggregate(User, :count) == count
      assert %{subject: "Your sign-in link"} = sent()
    end

    test "mistakes in what was typed still come back" do
      assert {:error, changeset} = sign_up(valid_user_attributes(%{password: "short"}))
      assert %{password: [_ | _]} = errors_on(changeset)

      assert {:error, changeset} = sign_up(valid_user_attributes(%{email: "no at sign"}))
      assert %{email: [_ | _]} = errors_on(changeset)

      # And a bad password for a known address is the same error, so it says nothing.
      user = confirmed_user_fixture()
      assert {:error, _} = sign_up(valid_user_attributes(%{email: user.email, password: "short"}))
    end

    test "it needs the login link builder, whatever the address" do
      assert_raise KeyError, fn ->
        Accounts.sign_up(valid_user_attributes(), &confirm_url/1)
      end
    end

    test "the rate limit counts" do
      put_config(rate_limits: [magic_link: {1, :minute}])
      email = unique_user_email()

      assert {:ok, _} = sign_up(valid_user_attributes(%{email: email}), ip: "9.9.9.9")

      assert {:error, {:rate_limited, _}} =
               sign_up(valid_user_attributes(%{email: email}), ip: "9.9.9.9")
    end
  end

  describe "the email hook" do
    defmodule Headers do
      @behaviour Dwarpal.Email.Hook

      @impl true
      def prepare(email, kind, assigns) do
        send(self(), {:prepared, kind, assigns})

        email
        |> Swoosh.Email.header("X-Test-Kind", Atom.to_string(kind))
        |> Swoosh.Email.reply_to("help@example.com")
      end
    end

    setup do
      put_config(email: [hook: Headers])
    end

    test "changes every email before it is delivered" do
      user = confirmed_user_fixture()
      Accounts.deliver_login_instructions(user, &login_url/1)

      assert %{headers: %{"X-Test-Kind" => "magic_link"}, reply_to: {_, "help@example.com"}} =
               sent()

      assert_received {:prepared, :magic_link, %{url: "https://app.test/log-in/" <> _}}
    end

    test "reaches the other kinds of email" do
      user = user_fixture()
      Accounts.deliver_user_confirmation_instructions(user, &confirm_url/1)
      assert %{headers: %{"X-Test-Kind" => "confirmation"}} = sent()
    end
  end
end
