defmodule Dwarpal.Accounts do
  @moduledoc """
  Users, sign-in and sessions.

  Covers registration, password and magic-link sign-in, email verification,
  password reset, changing the email address, the profile and server-side
  sessions.

  Functions that send email take a `url_fun`, a one-argument function that
  turns the token into the full link. The host app owns its routes, so it
  builds the URL:

      Accounts.deliver_user_confirmation_instructions(user, &url(~p"/users/confirm/\#{&1}"))
  """

  import Ecto.Query, warn: false

  alias Dwarpal.Accounts.{Identity, User, UserNotifier, UserToken}

  defp repo, do: Dwarpal.Config.get(:repo)

  ## Lookups

  @doc "Gets a user by email, or `nil`."
  def get_user_by_email(email) when is_binary(email), do: repo().get_by(User, email: email)

  @doc """
  Gets a user by email and password, or `nil` when either is wrong or password
  sign-in is disabled.
  """
  def get_user_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    user = get_user_by_email(email)

    if Dwarpal.Config.get([:sign_in, :password, :enabled]) and
         User.valid_password?(user, password),
       do: user
  end

  @doc "Gets a user by id, or `nil`."
  def get_user(id), do: repo().get(User, id)

  @doc "Gets a user by id. Raises if there is none."
  def get_user!(id), do: repo().get!(User, id)

  @doc "True once the user has verified their email address."
  def confirmed?(%User{confirmed_at: confirmed_at}), do: confirmed_at != nil

  ## Registration

  @doc """
  Registers a user.

  A password is required when password sign-in is enabled. The new account's
  email is unverified until `confirm_user/1`.
  """
  def register_user(attrs) do
    %User{}
    |> User.registration_changeset(attrs)
    |> repo().insert()
  end

  @doc """
  Like `register_user/1` for an account whose email is already proven, for
  example because the person followed an invitation link sent to that address.
  The account is created verified.
  """
  def register_verified_user(attrs) do
    %User{}
    |> User.registration_changeset(attrs)
    |> Ecto.Changeset.put_change(:confirmed_at, DateTime.utc_now(:second))
    |> repo().insert()
  end

  @doc "Changeset for the registration form."
  def change_user_registration(user \\ %User{}, attrs \\ %{}, opts \\ []) do
    User.registration_changeset(user, attrs, Keyword.put_new(opts, :hash_password, false))
  end

  ## Email verification (ID-06)

  @doc """
  Emails a verification link. Returns `{:error, :already_confirmed}` if the
  address is already verified.
  """
  def deliver_user_confirmation_instructions(%User{} = user, url_fun)
      when is_function(url_fun, 1) do
    if confirmed?(user) do
      {:error, :already_confirmed}
    else
      {token, user_token} = UserToken.build_email_token(user, "confirm", user.email)
      repo().insert!(user_token)
      UserNotifier.deliver_confirmation_instructions(user, url_fun.(token))
    end
  end

  @doc """
  Verifies the email behind `token`. The token is single-use.

  Provider identities with an unverified email (Microsoft) that were attached
  before the email was verified are removed, unless the person confirming is
  signed in as this very user. Without that, someone could create an account
  with another person's email through a provider, wait for the real owner to
  verify it, and keep access. Signed in as the user means the same person holds
  both the identity and the mailbox.

  ## Options

    * `:signed_in_user` - the user signed in on this browser, if any.
  """
  def confirm_user(token, opts \\ []) do
    signed_in = Keyword.get(opts, :signed_in_user)

    with {:ok, query} <- UserToken.verify_email_token_query(token, "confirm"),
         {%User{} = user, _token} <- repo().one(query),
         keep? = match?(%User{id: id} when id == user.id, signed_in),
         {:ok, %{user: user}} <- repo().transaction(confirm_user_multi(user, keep?)) do
      Dwarpal.Workspaces.after_user_verified(user)
      {:ok, user}
    else
      _ -> :error
    end
  end

  defp confirm_user_multi(user, keep_identities?) do
    multi =
      Ecto.Multi.new()
      |> Ecto.Multi.update(:user, User.confirm_changeset(user))
      |> Ecto.Multi.delete_all(:tokens, UserToken.by_user_and_contexts_query(user, ["confirm"]))

    if keep_identities?,
      do: multi,
      else: Ecto.Multi.delete_all(multi, :identities, unverified_identities_query(user))
  end

  # Identities whose email the provider did not vouch for.
  defp unverified_identities_query(user) do
    from i in Identity, where: i.user_id == ^user.id and not i.email_verified
  end

  ## Magic link (ID-02)

  @doc "Emails a single-use sign-in link."
  def deliver_login_instructions(%User{} = user, url_fun) when is_function(url_fun, 1) do
    {token, user_token} = UserToken.build_email_token(user, "magic_link", user.email)
    repo().insert!(user_token)
    UserNotifier.deliver_magic_link_instructions(user, url_fun.(token))
  end

  @doc "Gets the user a magic-link token belongs to, without using it up."
  def get_user_by_magic_link_token(token) do
    with {:ok, query} <- UserToken.verify_email_token_query(token, "magic_link"),
         {user, _token} <- repo().one(query) do
      user
    else
      _ -> nil
    end
  end

  @doc """
  Signs in with a magic-link token, which works once.

  Signing in also verifies an unverified email, since the link proves the
  user can read that mailbox. Returns `{:ok, {user, expired_tokens}}`; the
  tokens are sessions that were revoked, so the caller can disconnect their
  live sockets.
  """
  def login_user_by_magic_link(token) do
    with {:ok, query} <- UserToken.verify_email_token_query(token, "magic_link"),
         {user, token_struct} <- repo().one(query) do
      case repo().transaction(fn -> use_magic_link(user, token_struct) end) do
        {:ok, {:ok, {user, _expired}} = result} ->
          Dwarpal.Workspaces.after_user_verified(user)
          result

        {:ok, result} ->
          result

        {:error, _} ->
          {:error, :not_found}
      end
    else
      _ -> {:error, :not_found}
    end
  end

  defp use_magic_link(user, token_struct) do
    # Deleting is the single-use guard: only one caller removes the row.
    case repo().delete_all(from t in UserToken, where: t.id == ^token_struct.id) do
      {1, _} -> mark_confirmed(user)
      {0, _} -> repo().rollback(:already_used)
    end
  end

  defp mark_confirmed(%User{confirmed_at: nil} = user) do
    # An unverified account may be held by someone else, so every earlier
    # token is revoked before the address is marked as verified.
    user = repo().update!(User.confirm_changeset(user))
    repo().delete_all(unverified_identities_query(user))
    expired = repo().all(UserToken.by_user_and_contexts_query(user, :all))
    repo().delete_all(UserToken.by_user_and_contexts_query(user, :all))
    {:ok, {user, expired}}
  end

  defp mark_confirmed(user), do: {:ok, {user, []}}

  ## Password (ID-01, ID-07)

  @doc "Changeset for the change-password form."
  def change_user_password(user, attrs \\ %{}, opts \\ []) do
    User.password_changeset(user, attrs, Keyword.put_new(opts, :hash_password, false))
  end

  @doc """
  Changes the password of a signed-in user.

  When the account already has a password, `current_password` must match it.
  Every session is revoked, including the current one, and the revoked tokens
  are returned so the caller can sign the user in again.
  """
  def update_user_password(user, current_password, attrs) do
    changeset = User.password_changeset(user, attrs)

    if user.hashed_password && !User.valid_password?(user, current_password) do
      {:error,
       changeset |> Ecto.Changeset.add_error(:current_password, "is not valid") |> to_error()}
    else
      update_password_and_revoke(changeset, user)
    end
  end

  defp to_error(changeset), do: %{changeset | action: :update}

  defp update_password_and_revoke(changeset, user) do
    Ecto.Multi.new()
    |> Ecto.Multi.update(:user, changeset)
    |> Ecto.Multi.all(:tokens, UserToken.by_user_and_contexts_query(user, :all))
    |> Ecto.Multi.delete_all(:delete_tokens, UserToken.by_user_and_contexts_query(user, :all))
    |> repo().transaction()
    |> case do
      {:ok, %{user: user, tokens: tokens}} -> {:ok, {user, tokens}}
      {:error, :user, changeset, _} -> {:error, changeset}
    end
  end

  @doc "Emails a password reset link."
  def deliver_user_reset_password_instructions(%User{} = user, url_fun)
      when is_function(url_fun, 1) do
    {token, user_token} = UserToken.build_email_token(user, "reset_password", user.email)
    repo().insert!(user_token)
    UserNotifier.deliver_reset_password_instructions(user, url_fun.(token))
  end

  @doc "Gets the user a reset token belongs to, or `nil`."
  def get_user_by_reset_password_token(token) do
    with {:ok, query} <- UserToken.verify_email_token_query(token, "reset_password"),
         {user, _token} <- repo().one(query) do
      user
    else
      _ -> nil
    end
  end

  @doc """
  Resets the password. All the user's tokens are revoked, which signs them out
  everywhere and makes the reset link single-use.
  """
  def reset_user_password(user, attrs) do
    Ecto.Multi.new()
    |> Ecto.Multi.update(:user, User.password_changeset(user, attrs))
    |> Ecto.Multi.delete_all(:tokens, UserToken.by_user_and_contexts_query(user, :all))
    |> maybe_drop_unverified_identities(user)
    |> repo().transaction()
    |> case do
      {:ok, %{user: user}} -> {:ok, user}
      {:error, :user, changeset, _} -> {:error, changeset}
    end
  end

  # A reset link proves the mailbox, so identities attached to an unverified
  # account are dropped, as when the account is confirmed.
  defp maybe_drop_unverified_identities(multi, %User{confirmed_at: nil} = user),
    do: Ecto.Multi.delete_all(multi, :identities, unverified_identities_query(user))

  defp maybe_drop_unverified_identities(multi, _user), do: multi

  ## Changing the email (ID-08)

  @doc "Changeset for the change-email form."
  def change_user_email(user, attrs \\ %{}, opts \\ []) do
    User.email_changeset(user, attrs, opts)
  end

  @doc """
  Starts an email change: sends a confirmation link to the new address and a
  notice to the old one.

  When the account has a password, `current_password` must match it.
  """
  def request_user_email_change(%User{} = user, current_password, attrs, url_fun)
      when is_function(url_fun, 1) do
    changeset = User.email_changeset(user, attrs)

    cond do
      user.hashed_password && !User.valid_password?(user, current_password) ->
        {:error,
         changeset |> Ecto.Changeset.add_error(:current_password, "is not valid") |> to_error()}

      not changeset.valid? ->
        {:error, %{changeset | action: :update}}

      true ->
        new_email = Ecto.Changeset.get_change(changeset, :email)
        {token, user_token} = UserToken.build_email_token(user, "change:#{user.email}", new_email)
        repo().insert!(user_token)

        with {:ok, _} <- UserNotifier.deliver_change_email_notice(user, new_email),
             {:ok, _} <-
               UserNotifier.deliver_change_email_instructions(user, new_email, url_fun.(token)) do
          {:ok, new_email}
        end
    end
  end

  @doc """
  Completes an email change from the emailed token. The new address counts as
  verified, since the user just proved they can read it. The other tokens of
  the account are revoked.
  """
  def update_user_email(%User{} = user, token) do
    context = "change:#{user.email}"

    with {:ok, query} <- UserToken.verify_change_email_token_query(token, context),
         %UserToken{sent_to: new_email} <- repo().one(query),
         {:ok, %{user: user}} <- repo().transaction(update_email_multi(user, new_email)) do
      Dwarpal.Workspaces.after_user_verified(user)
      {:ok, user}
    else
      _ -> :error
    end
  end

  defp update_email_multi(user, new_email) do
    changeset =
      user
      |> User.email_changeset(%{email: new_email})
      |> Ecto.Changeset.change(confirmed_at: DateTime.utc_now(:second))

    Ecto.Multi.new()
    |> Ecto.Multi.update(:user, changeset)
    |> Ecto.Multi.delete_all(:tokens, UserToken.by_user_and_contexts_query(user, :all))
  end

  ## Profile (ID-15)

  @doc "Changeset for the profile form."
  def change_user_profile(user, attrs \\ %{}), do: User.profile_changeset(user, attrs)

  @doc "Updates name, avatar, locale and time zone."
  def update_user_profile(user, attrs) do
    user |> User.profile_changeset(attrs) |> repo().update()
  end

  ## Sessions (ID-09)

  @doc """
  Creates a session for the user and returns the raw token to keep in the
  cookie. Only its hash is stored.

  ## Options

    * `:remember_me` - keep the session for `session.remember_me_days` instead
      of `session.ttl_days`.
  """
  def generate_user_session_token(%User{} = user, opts \\ []) do
    {raw, user_token} = UserToken.build_session_token(user, opts)
    repo().insert!(user_token)
    raw
  end

  @doc "Gets the user for a session token, or `nil` if it is unknown or expired."
  def get_user_by_session_token(raw) when is_binary(raw) do
    case raw |> UserToken.verify_session_token_query() |> repo().one() do
      {user, _token} -> user
      nil -> nil
    end
  end

  def get_user_by_session_token(_), do: nil

  @doc "True when the session token was created with \"remember me\"."
  def remember_me_session?(raw) when is_binary(raw) do
    case raw |> UserToken.verify_session_token_query() |> repo().one() do
      {_user, token} -> token.remember_me
      nil -> false
    end
  end

  @doc "Ends one session: signs out of this device."
  def delete_user_session_token(raw) when is_binary(raw) do
    repo().delete_all(UserToken.by_token_and_context_query(UserToken.hash(raw), "session"))
    :ok
  end

  @doc """
  Ends every session of the user: signs out of all devices. Returns the
  deleted session tokens so their live sockets can be disconnected.
  """
  def delete_all_user_session_tokens(%User{} = user) do
    query = from t in UserToken, where: t.user_id == ^user.id and t.context == "session"
    tokens = repo().all(query)
    repo().delete_all(query)
    tokens
  end
end
