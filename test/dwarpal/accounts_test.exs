defmodule Dwarpal.AccountsTest do
  use Dwarpal.DataCase, async: true

  import Dwarpal.TestHelpers

  alias Dwarpal.Accounts
  alias Dwarpal.Accounts.{User, UserToken}

  describe "register_user/1" do
    test "registers a user with a hashed password and profile defaults" do
      email = unique_user_email()
      {:ok, user} = Accounts.register_user(valid_user_attributes(email: email))

      assert user.email == email
      assert is_binary(user.hashed_password)
      assert user.hashed_password =~ "$argon2"
      assert is_nil(user.password)
      assert is_nil(user.confirmed_at)
      assert user.locale == "en-IN"
      assert user.time_zone == nil
      refute Accounts.confirmed?(user)
    end

    test "requires email and password" do
      {:error, changeset} = Accounts.register_user(%{})
      assert %{email: ["can't be blank"], password: ["can't be blank"]} = errors_on(changeset)
    end

    test "validates the email format and length" do
      {:error, changeset} =
        Accounts.register_user(%{email: "not valid", password: valid_user_password()})

      assert %{email: ["must have the @ sign and no spaces"]} = errors_on(changeset)

      too_long = String.duplicate("a", 161)

      {:error, changeset} =
        Accounts.register_user(%{email: too_long <> "@x.com", password: valid_user_password()})

      assert "should be at most 160 character(s)" in errors_on(changeset).email
    end

    test "validates the password length" do
      {:error, changeset} =
        Accounts.register_user(%{email: unique_user_email(), password: "short"})

      assert "should be at least 12 character(s)" in errors_on(changeset).password

      {:error, changeset} =
        Accounts.register_user(%{
          email: unique_user_email(),
          password: String.duplicate("a", 257)
        })

      assert "should be at most 256 character(s)" in errors_on(changeset).password
    end

    test "email must be unique, ignoring case" do
      %{email: email} = user_fixture()
      {:error, changeset} = Accounts.register_user(valid_user_attributes(email: email))
      assert "has already been taken" in errors_on(changeset).email

      {:error, changeset} =
        Accounts.register_user(valid_user_attributes(email: String.upcase(email)))

      assert "has already been taken" in errors_on(changeset).email
    end

    test "the database enforces the unique email" do
      %{email: email} = user_fixture()

      {:error, changeset} =
        %User{}
        |> User.registration_changeset(valid_user_attributes(email: email),
          validate_unique: false
        )
        |> TestRepo.insert()

      assert "has already been taken" in errors_on(changeset).email
    end

    test "stores a name" do
      {:ok, user} = Accounts.register_user(valid_user_attributes(name: "Asha Rao"))
      assert user.name == "Asha Rao"
    end
  end

  describe "change_user_registration/3" do
    test "returns a changeset without hashing the password" do
      changeset = Accounts.change_user_registration(%User{}, valid_user_attributes())
      assert changeset.valid?
      assert get_change(changeset, :password)
      refute get_change(changeset, :hashed_password)
    end
  end

  describe "lookups" do
    test "get_user_by_email/1" do
      user = user_fixture()
      assert Accounts.get_user_by_email(user.email).id == user.id
      assert Accounts.get_user_by_email(String.upcase(user.email)).id == user.id
      refute Accounts.get_user_by_email("unknown@example.com")
    end

    test "get_user_by_email_and_password/2" do
      user = user_fixture()

      assert Accounts.get_user_by_email_and_password(user.email, valid_user_password()).id ==
               user.id

      refute Accounts.get_user_by_email_and_password(user.email, "wrong password!!")
      refute Accounts.get_user_by_email_and_password("nobody@example.com", valid_user_password())
    end

    test "get_user/1 and get_user!/1" do
      user = user_fixture()
      assert Accounts.get_user(user.id).id == user.id
      assert Accounts.get_user!(user.id).id == user.id
      refute Accounts.get_user(Ecto.UUID.generate())
      assert_raise Ecto.NoResultsError, fn -> Accounts.get_user!(Ecto.UUID.generate()) end
    end
  end

  describe "sessions" do
    test "generate and look up a session token" do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user)

      assert is_binary(token) and byte_size(token) == 32
      assert Accounts.get_user_by_session_token(token).id == user.id

      # Only a hash is stored.
      refute TestRepo.get_by(UserToken, token: token)
      assert TestRepo.get_by(UserToken, token: UserToken.hash(token), context: "session")
    end

    test "an unknown or malformed token finds nobody" do
      refute Accounts.get_user_by_session_token(:crypto.strong_rand_bytes(32))
      refute Accounts.get_user_by_session_token(nil)
    end

    test "a session expires after session.ttl_days" do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user)
      backdate(token, days: -15)
      refute Accounts.get_user_by_session_token(token)
    end

    test "a session is still valid just inside session.ttl_days" do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user)
      backdate(token, days: -13)
      assert Accounts.get_user_by_session_token(token)
    end

    test "remember me keeps the session for remember_me_days" do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user, remember_me: true)

      assert Accounts.remember_me_session?(token)
      backdate(token, days: -30)
      assert Accounts.get_user_by_session_token(token)
      backdate(token, days: -61)
      refute Accounts.get_user_by_session_token(token)
    end

    test "remember_me_session?/1" do
      user = user_fixture()
      refute Accounts.remember_me_session?(Accounts.generate_user_session_token(user))
      refute Accounts.remember_me_session?(:crypto.strong_rand_bytes(32))
    end

    test "delete_user_session_token/1 signs out of one device" do
      user = user_fixture()
      one = Accounts.generate_user_session_token(user)
      two = Accounts.generate_user_session_token(user)

      assert :ok = Accounts.delete_user_session_token(one)
      refute Accounts.get_user_by_session_token(one)
      assert Accounts.get_user_by_session_token(two)
    end

    test "delete_all_user_session_tokens/1 signs out of all devices" do
      user = user_fixture()
      other = user_fixture()
      one = Accounts.generate_user_session_token(user)
      two = Accounts.generate_user_session_token(user)
      keep = Accounts.generate_user_session_token(other)

      deleted = Accounts.delete_all_user_session_tokens(user)

      assert length(deleted) == 2
      refute Accounts.get_user_by_session_token(one)
      refute Accounts.get_user_by_session_token(two)
      assert Accounts.get_user_by_session_token(keep)
    end
  end

  describe "email verification" do
    test "deliver_user_confirmation_instructions/2 sends a link" do
      user = user_fixture()
      token = extract_user_token(&Accounts.deliver_user_confirmation_instructions(user, &1))

      assert TestRepo.get_by(UserToken,
               token: decode(token),
               context: "confirm",
               sent_to: user.email
             )
    end

    test "sends the email through the host mailer" do
      user = user_fixture()
      {:ok, email} = Accounts.deliver_user_confirmation_instructions(user, &"http://x/#{&1}")

      assert_received {:email, ^email}
      assert email.to == [{"", user.email}]
      assert email.from == {"Dwarpal Test", "no-reply@example.com"}
      assert email.subject == "Confirm your email address"
    end

    test "an already verified user gets no email" do
      user = confirmed_user_fixture()

      assert {:error, :already_confirmed} =
               Accounts.deliver_user_confirmation_instructions(user, &"http://x/#{&1}")

      refute_received {:email, _}
    end

    test "confirm_user/1 verifies the email once" do
      user = user_fixture()
      token = extract_user_token(&Accounts.deliver_user_confirmation_instructions(user, &1))

      assert {:ok, confirmed} = Accounts.confirm_user(token)
      assert Accounts.confirmed?(confirmed)
      assert :error = Accounts.confirm_user(token)
    end

    test "confirm_user/1 rejects bad, expired and wrong-context tokens" do
      user = user_fixture()
      assert :error = Accounts.confirm_user("not a token!")
      assert :error = Accounts.confirm_user(Base.url_encode64("nope", padding: false))

      token = extract_user_token(&Accounts.deliver_user_confirmation_instructions(user, &1))
      backdate_email_token(token, days: -8)
      assert :error = Accounts.confirm_user(token)

      login = extract_user_token(&Accounts.deliver_login_instructions(user, &1))
      assert :error = Accounts.confirm_user(login)
    end

    test "a token for an old email stops working after the email changes" do
      user = user_fixture()
      token = extract_user_token(&Accounts.deliver_user_confirmation_instructions(user, &1))

      TestRepo.update_all(from(u in User, where: u.id == ^user.id),
        set: [email: unique_user_email()]
      )

      assert :error = Accounts.confirm_user(token)
    end
  end

  describe "magic link" do
    test "sends a link and signs the user in once" do
      user = confirmed_user_fixture()
      token = extract_user_token(&Accounts.deliver_login_instructions(user, &1))

      assert Accounts.get_user_by_magic_link_token(token).id == user.id
      assert {:ok, {logged_in, []}} = Accounts.login_user_by_magic_link(token)
      assert logged_in.id == user.id
      assert {:error, :not_found} = Accounts.login_user_by_magic_link(token)
      refute Accounts.get_user_by_magic_link_token(token)
    end

    test "signing in with the link verifies an unverified email and revokes old tokens" do
      user = user_fixture()
      session = Accounts.generate_user_session_token(user)
      token = extract_user_token(&Accounts.deliver_login_instructions(user, &1))

      assert {:ok, {confirmed, expired}} = Accounts.login_user_by_magic_link(token)
      assert Accounts.confirmed?(confirmed)
      assert Enum.any?(expired, &(&1.token == UserToken.hash(session)))
      refute Accounts.get_user_by_session_token(session)
    end

    test "a confirmed user keeps their other sessions" do
      user = confirmed_user_fixture()
      session = Accounts.generate_user_session_token(user)
      token = extract_user_token(&Accounts.deliver_login_instructions(user, &1))

      assert {:ok, {_user, []}} = Accounts.login_user_by_magic_link(token)
      assert Accounts.get_user_by_session_token(session)
    end

    test "expires after magic_link.ttl_minutes" do
      user = confirmed_user_fixture()
      token = extract_user_token(&Accounts.deliver_login_instructions(user, &1))
      backdate_email_token(token, minutes: -16)

      refute Accounts.get_user_by_magic_link_token(token)
      assert {:error, :not_found} = Accounts.login_user_by_magic_link(token)
    end

    test "a malformed token is rejected" do
      refute Accounts.get_user_by_magic_link_token("???")
      assert {:error, :not_found} = Accounts.login_user_by_magic_link("???")
    end

    test "the link works for one caller only when used twice at once" do
      user = confirmed_user_fixture()
      token = extract_user_token(&Accounts.deliver_login_instructions(user, &1))

      results = for _ <- 1..2, do: Accounts.login_user_by_magic_link(token)
      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    end
  end

  describe "passwords" do
    test "change_user_password/3 returns a changeset" do
      changeset = Accounts.change_user_password(user_fixture(), %{password: "new password!!"})
      assert changeset.valid?
      refute get_change(changeset, :hashed_password)
    end

    test "update_user_password/3 changes the password and revokes every session" do
      user = user_fixture()
      session = Accounts.generate_user_session_token(user)

      assert {:ok, {updated, tokens}} =
               Accounts.update_user_password(user, valid_user_password(), %{
                 password: "brand new password"
               })

      assert Accounts.get_user_by_email_and_password(updated.email, "brand new password")
      refute Accounts.get_user_by_email_and_password(updated.email, valid_user_password())
      refute Accounts.get_user_by_session_token(session)
      assert length(tokens) == 1
    end

    test "update_user_password/3 needs the current password" do
      user = user_fixture()

      assert {:error, changeset} =
               Accounts.update_user_password(user, "wrong password!!", %{
                 password: "brand new password"
               })

      assert %{current_password: ["is not valid"]} = errors_on(changeset)
      assert Accounts.get_user_by_email_and_password(user.email, valid_user_password())
    end

    test "update_user_password/3 validates the new password" do
      user = user_fixture()

      assert {:error, changeset} =
               Accounts.update_user_password(user, valid_user_password(), %{password: "short"})

      assert "should be at least 12 character(s)" in errors_on(changeset).password
    end

    test "update_user_password/3 checks the confirmation" do
      user = user_fixture()

      assert {:error, changeset} =
               Accounts.update_user_password(user, valid_user_password(), %{
                 password: "brand new password",
                 password_confirmation: "different"
               })

      assert %{password_confirmation: ["does not match password"]} = errors_on(changeset)
    end

    test "a user without a password can set one without a current password" do
      {:ok, user} =
        TestRepo.insert(%User{email: unique_user_email(), locale: "en-IN", time_zone: "Etc/UTC"})

      assert {:ok, {updated, _}} =
               Accounts.update_user_password(user, nil, %{password: "brand new password"})

      assert Accounts.get_user_by_email_and_password(updated.email, "brand new password")
    end

    test "a passwordless account cannot sign in with a password" do
      {:ok, user} =
        TestRepo.insert(%User{email: unique_user_email(), locale: "en-IN", time_zone: "Etc/UTC"})

      refute Accounts.get_user_by_email_and_password(user.email, "anything at all!!")
      refute User.valid_password?(user, "")
    end
  end

  describe "password reset" do
    test "reset link sets a new password, signs out everywhere and works once" do
      user = confirmed_user_fixture()
      session = Accounts.generate_user_session_token(user)
      token = extract_user_token(&Accounts.deliver_user_reset_password_instructions(user, &1))

      assert Accounts.get_user_by_reset_password_token(token).id == user.id
      assert {:ok, updated} = Accounts.reset_user_password(user, %{password: "reset password ok"})

      assert Accounts.get_user_by_email_and_password(updated.email, "reset password ok")
      refute Accounts.get_user_by_session_token(session)
      refute Accounts.get_user_by_reset_password_token(token)
    end

    test "rejects short passwords and keeps the old one" do
      user = user_fixture()
      assert {:error, changeset} = Accounts.reset_user_password(user, %{password: "short"})
      assert "should be at least 12 character(s)" in errors_on(changeset).password
      assert Accounts.get_user_by_email_and_password(user.email, valid_user_password())
    end

    test "rejects bad, expired and wrong-context tokens" do
      user = user_fixture()
      refute Accounts.get_user_by_reset_password_token("???")

      token = extract_user_token(&Accounts.deliver_user_reset_password_instructions(user, &1))
      backdate_email_token(token, hours: -25)
      refute Accounts.get_user_by_reset_password_token(token)

      login = extract_user_token(&Accounts.deliver_login_instructions(user, &1))
      refute Accounts.get_user_by_reset_password_token(login)
    end
  end

  describe "changing the email" do
    test "change_user_email/3 requires a different, valid email" do
      user = user_fixture()

      assert %{email: ["did not change"]} =
               errors_on(Accounts.change_user_email(user, %{email: user.email}))

      assert %{email: [_]} = errors_on(Accounts.change_user_email(user, %{email: "bad"}))
      assert Accounts.change_user_email(user, %{email: unique_user_email()}).valid?
    end

    test "sends a link to the new address and a notice to the old one" do
      user = confirmed_user_fixture()
      new_email = unique_user_email()

      assert {:ok, ^new_email} =
               Accounts.request_user_email_change(
                 user,
                 valid_user_password(),
                 %{email: new_email},
                 &"http://x/#{&1}"
               )

      assert_received {:email,
                       %{to: [{"", ^new_email}], subject: "Confirm your new email address"}}

      assert_received {:email, %{to: [{"", old}], subject: "Email change requested"}}
      assert old == user.email
    end

    test "the link changes the email, verifies it and revokes other tokens" do
      user = user_fixture()
      session = Accounts.generate_user_session_token(user)
      new_email = unique_user_email()

      {:ok, _} =
        Accounts.request_user_email_change(
          user,
          valid_user_password(),
          %{email: new_email},
          &"http://x/#{&1}"
        )

      token = last_change_token(new_email)
      assert {:ok, updated} = Accounts.update_user_email(user, token)
      assert updated.email == new_email
      assert Accounts.confirmed?(updated)
      refute Accounts.get_user_by_session_token(session)
      assert :error = Accounts.update_user_email(updated, token)
    end

    test "needs the current password" do
      user = user_fixture()

      assert {:error, changeset} =
               Accounts.request_user_email_change(
                 user,
                 "wrong password!!",
                 %{email: unique_user_email()},
                 &"http://x/#{&1}"
               )

      assert %{current_password: ["is not valid"]} = errors_on(changeset)
      refute_received {:email, _}
    end

    test "rejects an invalid new email" do
      user = user_fixture()

      assert {:error, changeset} =
               Accounts.request_user_email_change(
                 user,
                 valid_user_password(),
                 %{email: "bad"},
                 &"http://x/#{&1}"
               )

      assert %{email: [_]} = errors_on(changeset)
    end

    test "a user without a password needs no current password" do
      {:ok, user} =
        TestRepo.insert(%User{email: unique_user_email(), locale: "en-IN", time_zone: "Etc/UTC"})

      assert {:ok, _} =
               Accounts.request_user_email_change(
                 user,
                 nil,
                 %{email: unique_user_email()},
                 &"http://x/#{&1}"
               )
    end

    test "rejects bad, expired and reused tokens" do
      user = user_fixture()
      assert :error = Accounts.update_user_email(user, "???")
      assert :error = Accounts.update_user_email(user, Base.url_encode64("nope", padding: false))

      new_email = unique_user_email()

      {:ok, _} =
        Accounts.request_user_email_change(
          user,
          valid_user_password(),
          %{email: new_email},
          &"http://x/#{&1}"
        )

      token = last_change_token(new_email)

      TestRepo.update_all(UserToken,
        set: [inserted_at: DateTime.add(DateTime.utc_now(:second), -8, :day)]
      )

      assert :error = Accounts.update_user_email(user, token)
    end

    test "fails if the new email was taken meanwhile" do
      user = user_fixture()
      new_email = unique_user_email()

      {:ok, _} =
        Accounts.request_user_email_change(
          user,
          valid_user_password(),
          %{email: new_email},
          &"http://x/#{&1}"
        )

      token = last_change_token(new_email)

      {:ok, _} = Accounts.register_user(valid_user_attributes(email: new_email))
      assert :error = Accounts.update_user_email(user, token)
    end
  end

  describe "profile" do
    test "update_user_profile/2 saves name, avatar, locale and time zone" do
      user = user_fixture()

      assert {:ok, updated} =
               Accounts.update_user_profile(user, %{
                 name: "Asha Rao",
                 avatar_url: "https://example.com/a.png",
                 locale: "hi-IN",
                 time_zone: "Asia/Kolkata"
               })

      assert {updated.name, updated.locale, updated.time_zone} ==
               {"Asha Rao", "hi-IN", "Asia/Kolkata"}
    end

    test "rejects unknown locales, bad time zones and non-http avatars" do
      user = user_fixture()

      assert {:error, changeset} =
               Accounts.update_user_profile(user, %{
                 locale: "fr-FR",
                 time_zone: "nowhere",
                 avatar_url: "javascript:alert(1)"
               })

      assert %{locale: ["is invalid"], time_zone: ["must look like Area/City"], avatar_url: [_]} =
               errors_on(changeset)
    end

    test "locale cannot be blank, and a blank time zone follows the workspace" do
      changeset = Accounts.change_user_profile(user_fixture(), %{locale: "", time_zone: ""})

      assert errors_on(changeset) == %{locale: ["can't be blank"]}
    end
  end

  # Helpers

  defp decode(token), do: UserToken.hash(Base.url_decode64!(token, padding: false))

  defp backdate(raw, shift) do
    TestRepo.update_all(
      from(t in UserToken, where: t.token == ^UserToken.hash(raw)),
      set: [inserted_at: shift_now(shift)]
    )
  end

  defp backdate_email_token(token, shift) do
    TestRepo.update_all(
      from(t in UserToken, where: t.token == ^decode(token)),
      set: [inserted_at: shift_now(shift)]
    )
  end

  defp shift_now(days: days), do: DateTime.add(DateTime.utc_now(:second), days, :day)
  defp shift_now(hours: hours), do: DateTime.add(DateTime.utc_now(:second), hours, :hour)
  defp shift_now(minutes: minutes), do: DateTime.add(DateTime.utc_now(:second), minutes, :minute)

  # The raw token only exists in the email, so read it from the message.
  defp last_change_token(new_email) do
    receive do
      {:email, %{to: [{"", ^new_email}], text_body: body}} ->
        [_, token] = Regex.run(~r{http://x/(\S+)}, body)
        token
    after
      0 -> flunk("no change-email message was delivered")
    end
  end

  describe "a time zone on the profile" do
    test "must be one that exists" do
      user = Dwarpal.TestHelpers.user_fixture()

      assert {:error, changeset} =
               Dwarpal.Accounts.update_user_profile(user, %{time_zone: "Mars/Olympus"})

      assert %{time_zone: ["is not a known time zone"]} = errors_on(changeset)
      assert {:ok, _} = Dwarpal.Accounts.update_user_profile(user, %{time_zone: "Asia/Kolkata"})
    end
  end
end
