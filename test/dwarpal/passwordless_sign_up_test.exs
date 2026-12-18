defmodule Dwarpal.PasswordlessSignUpTest do
  # Changes the global config.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.Accounts

  defp login_url(token), do: "https://app.test/log-in/#{token}"

  defp sign_up(attrs, opts \\ []),
    do: Accounts.sign_up_passwordless(attrs, &login_url/1, opts)

  defp sent do
    receive do
      {:email, email} -> email
    after
      0 -> nil
    end
  end

  test "registers the person with no password and emails a sign-in link" do
    email = unique_user_email()

    assert {:ok, ^email} = sign_up(%{email: email})

    user = Accounts.get_user_by_email(email)
    assert user.hashed_password == nil
    refute Accounts.confirmed?(user)

    assert %{text_body: text} = sent()
    assert text =~ "https://app.test/log-in/"
  end

  test "following the link signs them in and verifies the address" do
    email = unique_user_email()
    {:ok, _} = sign_up(%{"email" => email})

    %{text_body: text} = sent()
    [_, token] = Regex.run(~r{https://app.test/log-in/(\S+)}, text)

    assert {:ok, {user, _}} = Accounts.login_user_by_magic_link(token)
    assert Accounts.confirmed?(user)
  end

  test "a bad email is a form error and nothing is sent" do
    assert {:error, changeset} = sign_up(%{email: "nope"})
    assert %{email: [_ | _]} = errors_on(changeset)
    assert sent() == nil
  end

  test "an address that is taken is a form error" do
    user = user_fixture()

    assert {:error, changeset} = sign_up(%{email: user.email})
    assert %{email: ["has already been taken"]} = errors_on(changeset)
    assert sent() == nil
  end

  test "is refused when magic-link sign-in is off" do
    put_config(sign_in: [magic_link: [enabled: false]])

    assert {:error, :disabled} = sign_up(%{email: unique_user_email()})
    assert sent() == nil
  end

  describe "quiet" do
    setup do
      put_config(sign_in: [registration: [quiet: true]])
    end

    test "an existing address gets a sign-in link and no error" do
      user = user_fixture()

      assert {:ok, email} = sign_up(%{email: user.email})
      assert email == user.email
      assert %{text_body: text} = sent()
      assert text =~ "https://app.test/log-in/"
    end

    test "a new address is registered as usual" do
      email = unique_user_email()
      assert {:ok, ^email} = sign_up(%{email: email})
      assert Accounts.get_user_by_email(email)
    end
  end
end
