defmodule Dwarpal.LegacyHasherTest do
  # Changes the global config.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.Accounts
  alias Dwarpal.Accounts.User
  alias Dwarpal.LegacyHasher
  alias Dwarpal.LegacyHasher.Bcrypt, as: BcryptHasher

  @password "an old password 1"

  defp bcrypt(password \\ @password), do: Bcrypt.hash_pwd_salt(password, log_rounds: 4)

  # A user whose stored hash is `hash`, as if it came from the old system.
  defp user_with_hash(hash) do
    user = confirmed_user_fixture()
    TestRepo.update_all(from(u in User, where: u.id == ^user.id), set: [hashed_password: hash])
    Accounts.get_user!(user.id)
  end

  describe "without a legacy module" do
    test "a bcrypt hash is not accepted" do
      user = user_with_hash(bcrypt())
      refute User.valid_password?(user, @password)
      assert {:error, :invalid_credentials} = Accounts.authenticate(user.email, @password)
      refute LegacyHasher.legacy?(user.hashed_password)
    end
  end

  describe "with Dwarpal.LegacyHasher.Bcrypt" do
    setup do
      put_config(sign_in: [password: [legacy_hasher: BcryptHasher]])
    end

    test "knows its hashes" do
      for prefix <- ["$2a$", "$2b$", "$2y$"], do: assert(BcryptHasher.handles?(prefix <> "04$x"))
      refute BcryptHasher.handles?("$argon2id$v=19$m=65536,t=3,p=4$x")
      refute BcryptHasher.handles?("plain")
      assert LegacyHasher.legacy?(bcrypt())
      refute LegacyHasher.legacy?(Argon2.hash_pwd_salt("x"))
      refute LegacyHasher.legacy?(nil)
    end

    test "a right password signs in, and the hash becomes Argon2" do
      user = user_with_hash(bcrypt())
      assert User.legacy_hash?(user)

      assert {:ok, signed_in} = Accounts.authenticate(user.email, @password)
      assert String.starts_with?(signed_in.hashed_password, "$argon2")

      stored = Accounts.get_user!(user.id)
      assert stored.hashed_password == signed_in.hashed_password
      refute User.legacy_hash?(stored)

      # The new hash works, and the old one is gone.
      assert {:ok, _} = Accounts.authenticate(user.email, @password)

      assert TestRepo.exists?(
               from e in Dwarpal.Audit.Event,
                 where: e.action == "user.password_rehashed" and e.actor_id == ^user.id
             )
    end

    test "a wrong password does not change the hash" do
      hash = bcrypt()
      user = user_with_hash(hash)

      assert {:error, :invalid_credentials} =
               Accounts.authenticate(user.email, "wrong password 1")

      assert Accounts.get_user!(user.id).hashed_password == hash
    end

    test "get_user_by_email_and_password/2 also moves the hash" do
      user = user_with_hash(bcrypt())
      assert %User{} = found = Accounts.get_user_by_email_and_password(user.email, @password)
      assert String.starts_with?(found.hashed_password, "$argon2")
    end

    test "the password gate for settings accepts a legacy hash too" do
      user = user_with_hash(bcrypt())
      assert User.valid_password?(user, @password)
    end

    test "a hash nobody understands is refused" do
      user = user_with_hash("$scrypt$something")
      refute User.valid_password?(user, @password)
      assert {:error, :invalid_credentials} = Accounts.authenticate(user.email, @password)
    end

    test "two sign-ins at once leave a good hash" do
      user = user_with_hash(bcrypt())

      results =
        1..2
        |> Task.async_stream(fn _ -> Accounts.authenticate(user.email, @password) end)
        |> Enum.map(fn {:ok, result} -> result end)

      assert Enum.all?(results, &match?({:ok, _}, &1))
      assert {:ok, _} = Accounts.authenticate(user.email, @password)
    end

    test "count/0 says how many are left" do
      before = LegacyHasher.count()
      user_with_hash(bcrypt())
      user = user_with_hash(bcrypt())
      assert LegacyHasher.count() == before + 2

      Accounts.authenticate(user.email, @password)
      assert LegacyHasher.count() == before + 1
    end
  end

  describe "config" do
    test "a module that is not a hasher is refused" do
      assert_raise ArgumentError, ~r/handles\?\/1 and verify\/2/, fn ->
        Dwarpal.Config.load!(
          Keyword.put(Dwarpal.Config.get(), :sign_in, password: [legacy_hasher: String])
        )
      end

      on_exit(fn -> :ok end)
    end

    test "nil is the default" do
      assert LegacyHasher.configured() == nil
    end
  end
end
