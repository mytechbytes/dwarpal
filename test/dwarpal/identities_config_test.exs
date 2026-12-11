defmodule Dwarpal.IdentitiesConfigTest do
  # Changes the global config, so it cannot run alongside other tests.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, Identities}
  alias Dwarpal.Accounts.User

  defp claims do
    n = System.unique_integer([:positive])

    %{
      uid: "uid-#{n}",
      email: "oauth#{n}@example.com",
      email_verified: true,
      name: "Pat",
      avatar_url: nil
    }
  end

  describe "with magic links off" do
    setup do
      put_config(sign_in: [magic_link: [enabled: false]])
      :ok
    end

    test "the only sign-in method cannot be removed" do
      {:ok, user, :created} = Identities.sign_in_with_provider(:google, claims())

      refute Identities.can_unlink?(user, :google)
      assert {:error, :last_sign_in_method} = Identities.unlink_identity(user, :google)
      assert [_] = Identities.list_identities(user)
    end

    test "can be removed when the user has a password" do
      user = confirmed_user_fixture()
      {:ok, _} = Identities.link_identity(user, :google, claims())

      assert :ok = Identities.unlink_identity(user, :google)
    end

    test "can be removed when another identity remains" do
      {:ok, user, :created} = Identities.sign_in_with_provider(:google, claims())
      {:ok, _} = Identities.link_identity(user, :microsoft, claims())

      assert :ok = Identities.unlink_identity(user, :google)
      assert {:error, :last_sign_in_method} = Identities.unlink_identity(user, :microsoft)
    end

    test "a password does not count when password sign-in is off" do
      put_config(sign_in: [password: [enabled: false]])
      user = confirmed_user_fixture()
      {:ok, _} = Identities.link_identity(user, :google, claims())

      assert {:error, :last_sign_in_method} = Identities.unlink_identity(user, :google)
    end
  end

  describe "identities on an unverified account" do
    setup do
      {:ok, user, :created} =
        Identities.sign_in_with_provider(:microsoft, %{claims() | email_verified: false})

      refute Accounts.confirmed?(user)
      %{user: user}
    end

    test "are dropped when the email is confirmed by someone not signed in as the user", %{
      user: user
    } do
      token = extract_user_token(&Accounts.deliver_user_confirmation_instructions(user, &1))

      assert {:ok, confirmed} = Accounts.confirm_user(token)
      assert Accounts.confirmed?(confirmed)
      assert Identities.list_identities(user) == []
    end

    test "are dropped when someone else is signed in", %{user: user} do
      token = extract_user_token(&Accounts.deliver_user_confirmation_instructions(user, &1))

      assert {:ok, _} = Accounts.confirm_user(token, signed_in_user: confirmed_user_fixture())
      assert Identities.list_identities(user) == []
    end

    test "are kept when the person confirming is signed in as the user", %{user: user} do
      token = extract_user_token(&Accounts.deliver_user_confirmation_instructions(user, &1))

      assert {:ok, _} = Accounts.confirm_user(token, signed_in_user: user)
      assert [_] = Identities.list_identities(user)
    end

    test "are dropped when the email is proved with a magic link", %{user: user} do
      token = extract_user_token(&Accounts.deliver_login_instructions(user, &1))

      assert {:ok, {confirmed, _}} = Accounts.login_user_by_magic_link(token)
      assert Accounts.confirmed?(confirmed)
      assert Identities.list_identities(user) == []
    end

    test "are dropped when the password is reset", %{user: user} do
      assert {:ok, _} = Accounts.reset_user_password(user, %{password: "a brand new password"})
      assert Identities.list_identities(user) == []
    end

    test "verified identities survive these steps" do
      {:ok, user, :created} = Identities.sign_in_with_provider(:google, claims())
      {:ok, _} = Accounts.reset_user_password(user, %{password: "a brand new password"})
      assert [_] = Identities.list_identities(user)

      unconfirmed = TestRepo.update!(Ecto.Changeset.change(user, confirmed_at: nil))
      token = extract_user_token(&Accounts.deliver_login_instructions(unconfirmed, &1))
      {:ok, _} = Accounts.login_user_by_magic_link(token)
      assert [_] = Identities.list_identities(user)
    end

    test "a user without an identity is unaffected" do
      user = user_fixture()
      token = extract_user_token(&Accounts.deliver_user_confirmation_instructions(user, &1))
      assert {:ok, %User{}} = Accounts.confirm_user(token)
    end
  end
end
