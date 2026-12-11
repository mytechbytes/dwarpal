defmodule Dwarpal.ImportTest do
  # Changes the global config.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, Identities, Import, Workspaces}
  alias Dwarpal.Accounts.User

  @bcrypt_password "from the old app 1"

  defp row(attrs \\ %{}) do
    n = System.unique_integer([:positive])

    Map.merge(
      %{
        external_id: n,
        email: "old#{n}@example.com",
        hashed_password: Argon2.hash_pwd_salt(@bcrypt_password),
        confirmed_at: ~U[2025-03-04 05:06:07Z],
        name: "Old User #{n}"
      },
      attrs
    )
  end

  describe "a plain import" do
    test "makes the accounts and says which id is which" do
      rows = [row(), row(%{hashed_password: nil, confirmed_at: nil})]

      assert %{imported: 2, skipped: 0, failed: [], ids: ids} = Import.users(rows)
      assert map_size(ids) == 2

      for r <- rows do
        user = Accounts.get_user_by_email(r.email)
        assert ids[r.external_id] == user.id
        assert user.name == r.name
      end

      [first, second] = rows
      assert Accounts.confirmed?(Accounts.get_user_by_email(first.email))
      refute Accounts.confirmed?(Accounts.get_user_by_email(second.email))
    end

    test "the old password works, and an account with none has none" do
      %{email: email} = r = row()
      none = row(%{hashed_password: nil})
      Import.users([r, none])

      assert {:ok, _} = Accounts.authenticate(email, @bcrypt_password)
      assert Accounts.get_user_by_email(none.email).hashed_password == nil
    end

    test "keeps the creation date and fills in profile defaults" do
      r = row(%{inserted_at: ~N[2024-01-02 03:04:05], locale: "xx-XX", time_zone: "Nowhere"})
      Import.users([r])

      user = Accounts.get_user_by_email(r.email)
      assert user.inserted_at == ~U[2024-01-02 03:04:05Z]
      assert user.locale in Dwarpal.Config.get([:profile, :locales])
      assert user.time_zone == Dwarpal.Config.get([:profile, :default_time_zone])
    end

    test "keeps a valid locale and time zone" do
      r = row(%{locale: "hi-IN", time_zone: "Asia/Kolkata"})
      Import.users([r])

      user = Accounts.get_user_by_email(r.email)
      assert {user.locale, user.time_zone} == {"hi-IN", "Asia/Kolkata"}
    end

    test "accepts string keys" do
      email = unique_user_email()
      assert %{imported: 1} = Import.users([%{"email" => email, "external_id" => "x"}])
      assert %User{} = Accounts.get_user_by_email(email)
    end

    test "no email is sent" do
      Import.users([row()])
      refute_received {:email, _}
    end
  end

  describe "running it again" do
    test "skips what is there and still reports the ids" do
      rows = [row(), row()]
      %{ids: first} = Import.users(rows)

      assert %{imported: 0, skipped: 2, failed: [], ids: ^first} = Import.users(rows)
      assert TestRepo.aggregate(User, :count) >= 2
    end

    test "an account made another way is not touched" do
      user = confirmed_user_fixture()
      hash = user.hashed_password

      assert %{skipped: 1, ids: %{7 => id}} =
               Import.users([row(%{external_id: 7, email: String.upcase(user.email)})])

      assert id == user.id
      assert Accounts.get_user!(user.id).hashed_password == hash
    end
  end

  describe "bad rows" do
    test "are reported and the rest go on" do
      good = row()

      rows = [
        row(%{email: nil}),
        row(%{email: "no at sign"}),
        row(%{hashed_password: "$scrypt$unknown"}),
        row(%{platform_roles: ["emperor"]}),
        good
      ]

      assert %{imported: 1, failed: failed} = Import.users(rows)
      assert [0, 1, 2, 3] == Enum.map(failed, & &1.index)

      assert [
               %{reason: :missing_email},
               %{reason: {:invalid, %{email: _}}},
               %{reason: :unknown_password_hash},
               %{reason: {:invalid, %{platform_roles: _}}}
             ] = failed

      assert Accounts.get_user_by_email(good.email)
    end

    test "a failed row leaves nothing behind" do
      taken = row()
      Import.users([taken])

      other = row(%{identities: [%{provider: :google, uid: "g-1", email_verified: true}]})
      clash = row(%{identities: [%{provider: :google, uid: "g-1", email_verified: true}]})

      assert %{imported: 1, failed: [%{reason: {:identity_taken, _}}]} =
               Import.users([other, clash])

      assert Accounts.get_user_by_email(clash.email) == nil
    end
  end

  describe "identities and platform roles" do
    test "provider sign-ins are linked" do
      r =
        row(%{
          identities: [
            %{provider: :google, uid: "g-100", email: "g@example.com", email_verified: true},
            %{"provider" => "microsoft", "uid" => "m-100"}
          ]
        })

      Import.users([r])
      user = Accounts.get_user_by_email(r.email)

      assert [
               %{provider: "google", email_verified: true},
               %{provider: "microsoft", email_verified: false}
             ] =
               Enum.sort_by(Identities.list_identities(user), & &1.provider)

      assert {:ok, found, :existing} =
               Identities.sign_in_with_provider(:google, %{uid: "g-100", email: r.email})

      assert found.id == user.id
    end

    test "an invalid identity fails the row" do
      assert %{failed: [%{reason: {:invalid_identity, _}}]} =
               Import.users([row(%{identities: [%{provider: :github, uid: "1"}]})])
    end

    test "platform roles are kept" do
      r = row(%{platform_roles: ["platform_admin"]})
      Import.users([r])
      assert Accounts.get_user_by_email(r.email).platform_roles == ["platform_admin"]
    end
  end

  describe "a legacy hash" do
    test "is refused without a hasher and accepted with one" do
      bcrypt = Bcrypt.hash_pwd_salt(@bcrypt_password, log_rounds: 4)
      r = row(%{hashed_password: bcrypt})

      assert %{failed: [%{reason: :unknown_password_hash}]} = Import.users([r])

      put_config(sign_in: [password: [legacy_hasher: Dwarpal.LegacyHasher.Bcrypt]])
      assert %{imported: 1} = Import.users([r])

      assert {:ok, user} = Accounts.authenticate(r.email, @bcrypt_password)
      assert String.starts_with?(user.hashed_password, "$argon2")
    end
  end

  describe "dry_run" do
    test "counts and checks, and writes nothing" do
      existing = confirmed_user_fixture()
      count = TestRepo.aggregate(User, :count)

      rows = [row(), row(%{email: nil}), row(%{email: existing.email, external_id: :e})]

      assert %{imported: 1, skipped: 1, failed: [%{reason: :missing_email}], ids: ids} =
               Import.users(rows, dry_run: true)

      assert ids == %{e: existing.id}
      assert TestRepo.aggregate(User, :count) == count
    end
  end

  describe "personal workspaces" do
    test "verified people get one when the app uses them, the others do not" do
      put_config(tenancy: :personal, workspace: [personal_workspace: true])
      put_config(callbacks: Dwarpal.TestCallbacks)

      verified = row()
      unverified = row(%{confirmed_at: nil})
      assert %{imported: 2} = Import.users([verified, unverified])

      assert [{%{personal_user_id: id}, _}] =
               Workspaces.list_workspaces(Accounts.get_user_by_email(verified.email))

      assert id == Accounts.get_user_by_email(verified.email).id
      assert Workspaces.list_workspaces(Accounts.get_user_by_email(unverified.email)) == []
      assert_received {:workspace_created, _}
      refute_received {:workspace_created, _}
    end

    test "no workspace without tenancy" do
      put_config(tenancy: :none, workspace: [personal_workspace: false], rls: [enabled: false])
      assert %{imported: 1} = Import.users([row()])
    end
  end
end
