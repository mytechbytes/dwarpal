defmodule Dwarpal.IdentitiesTest do
  use Dwarpal.DataCase, async: true

  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, Identities}
  alias Dwarpal.Accounts.{Identity, User}

  defp claims(attrs \\ %{}) do
    n = System.unique_integer([:positive])

    Map.merge(
      %{
        uid: "uid-#{n}",
        email: "oauth#{n}@example.com",
        email_verified: true,
        name: "Pat Doe",
        avatar_url: "https://example.com/a.png"
      },
      Map.new(attrs)
    )
  end

  describe "sign_in_with_provider/2 for a new person" do
    test "creates a verified user with an identity when the provider vouches for the email" do
      claims = claims()
      assert {:ok, user, :created} = Identities.sign_in_with_provider(:google, claims)

      assert user.email == claims.email
      assert Accounts.confirmed?(user)
      assert user.name == "Pat Doe"
      assert user.avatar_url == "https://example.com/a.png"
      assert is_nil(user.hashed_password)
      assert user.locale == "en-IN"

      assert [%Identity{provider: "google", provider_uid: uid, email_verified: true}] =
               Identities.list_identities(user)

      assert uid == claims.uid
    end

    test "creates an unverified user when the provider's email is not trusted" do
      assert {:ok, user, :created} =
               Identities.sign_in_with_provider(:microsoft, claims(email_verified: false))

      refute Accounts.confirmed?(user)
      assert [%Identity{email_verified: false}] = Identities.list_identities(user)
    end

    test "drops a picture that is not an http(s) URL" do
      assert {:ok, user, :created} =
               Identities.sign_in_with_provider(
                 :google,
                 claims(avatar_url: "javascript:alert(1)")
               )

      assert is_nil(user.avatar_url)
    end

    test "needs an email" do
      for email <- [nil, ""] do
        assert {:error, :no_email} =
                 Identities.sign_in_with_provider(:google, claims(email: email))
      end
    end

    test "returns the changeset when the email is invalid" do
      assert {:error, %Ecto.Changeset{} = changeset} =
               Identities.sign_in_with_provider(:google, claims(email: "not an email"))

      assert %{email: [_]} = errors_on(changeset)
    end

    test "creates nothing when the identity cannot be saved" do
      assert {:error, %Ecto.Changeset{}} = Identities.sign_in_with_provider(:github, claims())
      assert TestRepo.aggregate(User, :count) == 0
    end
  end

  describe "sign_in_with_provider/2 for a known identity" do
    test "signs in the same user, matching on the provider id and not the email" do
      claims = claims()
      {:ok, user, :created} = Identities.sign_in_with_provider(:google, claims)

      changed = %{claims | email: "renamed@example.com"}
      assert {:ok, same, :existing} = Identities.sign_in_with_provider(:google, changed)
      assert same.id == user.id
      assert same.email == claims.email
      assert [%Identity{email: "renamed@example.com"}] = Identities.list_identities(user)
    end

    test "the same uid at another provider is a different identity" do
      claims = claims()
      {:ok, google_user, :created} = Identities.sign_in_with_provider(:google, claims)

      other = %{claims | email: "other@example.com"}
      assert {:ok, ms_user, :created} = Identities.sign_in_with_provider(:microsoft, other)
      refute ms_user.id == google_user.id
    end
  end

  describe "sign_in_with_provider/2 when the email already has an account" do
    test "links automatically when both sides are verified" do
      user = confirmed_user_fixture()
      claims = claims(email: user.email)

      assert {:ok, found, :linked} = Identities.sign_in_with_provider(:google, claims)
      assert found.id == user.id
      assert [%Identity{provider: "google"}] = Identities.list_identities(user)
      assert {:ok, _, :existing} = Identities.sign_in_with_provider(:google, claims)
    end

    test "matches the email regardless of case" do
      user = confirmed_user_fixture()
      claims = claims(email: String.upcase(user.email))
      assert {:ok, %{id: id}, :linked} = Identities.sign_in_with_provider(:google, claims)
      assert id == user.id
    end

    test "asks the user to sign in when the provider's email is not trusted" do
      user = confirmed_user_fixture()
      claims = claims(email: user.email, email_verified: false)

      assert {:needs_link, pending} = Identities.sign_in_with_provider(:microsoft, claims)
      assert %{provider: "microsoft", uid: uid, email: email} = pending
      assert {uid, email} == {claims.uid, user.email}
      assert Identities.list_identities(user) == []
    end

    test "asks the user to sign in when the account's own email is unverified" do
      user = user_fixture()
      claims = claims(email: user.email)

      assert {:needs_link, _pending} = Identities.sign_in_with_provider(:google, claims)
      assert Identities.list_identities(user) == []
    end
  end

  describe "link_pending/2" do
    setup do
      user = confirmed_user_fixture()

      {:needs_link, pending} =
        Identities.sign_in_with_provider(
          :microsoft,
          claims(email: user.email, email_verified: false)
        )

      %{user: user, pending: pending}
    end

    test "links once the user has signed in to the matching account", %{
      user: user,
      pending: pending
    } do
      assert {:ok, %Identity{provider: "microsoft"}} = Identities.link_pending(user, pending)
      assert [_] = Identities.list_identities(user)
    end

    test "does nothing without a pending identity", %{user: user} do
      assert {:error, :no_pending} = Identities.link_pending(user, nil)
    end

    test "refuses a different account", %{pending: pending} do
      other = confirmed_user_fixture()
      assert {:error, :email_mismatch} = Identities.link_pending(other, pending)
      assert Identities.list_identities(other) == []
    end

    test "refuses an unverified account", %{user: user, pending: pending} do
      unconfirmed = %{user | confirmed_at: nil}
      assert {:error, :unconfirmed} = Identities.link_pending(unconfirmed, pending)
    end

    test "refuses a pending identity that is too old", %{user: user, pending: pending} do
      stale = %{pending | at: pending.at - 16 * 60}
      assert {:error, :expired} = Identities.link_pending(user, stale)
      assert {:error, :expired} = Identities.link_pending(user, Map.delete(pending, :at))
    end

    test "refuses a pending identity without an email", %{user: user, pending: pending} do
      assert {:error, :email_mismatch} = Identities.link_pending(user, %{pending | email: nil})
    end
  end

  describe "link_identity/3" do
    test "adds a provider to a signed-in user" do
      user = confirmed_user_fixture()
      claims = claims(email: "someone-else@example.com")

      assert {:ok, %Identity{} = identity} = Identities.link_identity(user, :google, claims)
      assert Identities.get_identity(user, :google).id == identity.id
      refute Identities.get_identity(user, :microsoft)
    end

    test "linking the same identity again is fine" do
      user = confirmed_user_fixture()
      claims = claims()
      {:ok, first} = Identities.link_identity(user, :google, claims)
      assert {:ok, again} = Identities.link_identity(user, :google, claims)
      assert again.id == first.id
    end

    test "refuses an identity that belongs to someone else" do
      claims = claims()
      {:ok, _owner, :created} = Identities.sign_in_with_provider(:google, claims)

      assert {:error, :taken} =
               Identities.link_identity(confirmed_user_fixture(), :google, claims)
    end

    test "refuses a second identity for the same provider" do
      user = confirmed_user_fixture()
      {:ok, _} = Identities.link_identity(user, :google, claims())
      assert {:error, :already_linked} = Identities.link_identity(user, :google, claims())
    end

    test "returns the changeset for an unknown provider" do
      user = confirmed_user_fixture()
      assert {:error, %Ecto.Changeset{}} = Identities.link_identity(user, :github, claims())
    end
  end

  describe "unlink_identity/2 and can_unlink?/2" do
    test "removes an identity when the user has a password" do
      user = confirmed_user_fixture()
      {:ok, _} = Identities.link_identity(user, :google, claims())

      assert Identities.can_unlink?(user, :google)
      assert :ok = Identities.unlink_identity(user, :google)
      assert Identities.list_identities(user) == []
    end

    test "not found" do
      user = confirmed_user_fixture()
      assert {:error, :not_found} = Identities.unlink_identity(user, :google)
      refute Identities.can_unlink?(user, :google)
    end

    test "accepts a provider given as text" do
      user = confirmed_user_fixture()
      {:ok, _} = Identities.link_identity(user, :google, claims())
      assert Identities.can_unlink?(user, "google")
    end
  end
end
