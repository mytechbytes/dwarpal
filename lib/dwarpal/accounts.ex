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

  ## Sending in the background

  `request_login_link/3`, `request_password_reset/3` and `sign_up/3` answer the
  same way whether or not the address has an account, but sending the email
  takes as long as the mail server does, and only an address with an account
  gets one. A visitor timing the answer could tell the two apart. Set
  `email: [async: true]` in the config, or pass `async: true` to one call, and
  the email (and the token behind it) is made in a background task, so the
  answer comes back at once for every address. A failure is then only logged,
  and tests that look at the mailbox call `await_deliveries/1` first.
  """

  require Logger
  import Ecto.Query, warn: false

  alias Dwarpal.{Audit, RateLimit, Telemetry}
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
       do: rehash_password(user, password)
  end

  ## Signing in with a password (ID-01, SE-01, SE-02)

  @type auth_error :: :invalid_credentials | :locked | :captcha | {:rate_limited, pos_integer()}

  @doc """
  Checks an email and password the way a sign-in form should.

  Unlike `get_user_by_email_and_password/2` it applies the sign-in rate limit
  (per IP and per email), counts failures and locks password sign-in after
  `lockout.max_attempts` of them, and records the audit log and telemetry.

  Options: `:ip` - the client address as a string (see `Dwarpal.Auth.client_ip/1`);
  `:captcha` - the answer to the check (see `Dwarpal.Captcha`).

  Returns `{:ok, user}` or `{:error, reason}`: `:invalid_credentials`,
  `:locked`, `:captcha` (the check is needed and failed), or `{:rate_limited, seconds}`. Show the same message for the first
  two when you do not want to reveal that an account exists; a locked account
  is told by email.
  """
  @spec authenticate(String.t(), String.t(), keyword()) ::
          {:ok, User.t()} | {:error, auth_error()}
  def authenticate(email, password, opts \\ []) when is_binary(email) and is_binary(password) do
    ip = opts[:ip]

    case RateLimit.check(:sign_in, ip: ip, email: email) do
      :ok ->
        user = get_user_by_email(email)

        case Dwarpal.Captcha.check(:sign_in, opts[:captcha], %{ip: ip, email: email, user: user}) do
          :ok ->
            verify_password(user, email, password, ip)

          {:error, :captcha} = error ->
            Telemetry.count([:sign_in, :failure], %{reason: :captcha, user_id: nil, ip: ip})
            error
        end

      {:error, _} = limited ->
        Telemetry.count([:sign_in, :failure], %{reason: :rate_limited, user_id: nil, ip: ip})
        limited
    end
  end

  defp verify_password(user, email, password, ip) do
    cond do
      not Dwarpal.Config.get([:sign_in, :password, :enabled]) ->
        failed(:invalid_credentials, user, email, ip)

      Dwarpal.Sso.enforced_for?(email) ->
        # SSO is the only way in for this email's domain (ID-14).
        User.valid_password?(nil, password)
        failed(:sso_required, user, email, ip)

      user && suspended?(user) ->
        # Same work as a real check, so timing does not give the account away.
        User.valid_password?(nil, password)
        failed(:suspended, user, email, ip)

      user && locked?(user) ->
        # Same work as a real check, so the time does not give the lock away.
        User.valid_password?(nil, password)
        failed(:locked, user, email, ip)

      User.valid_password?(user, password) ->
        clear_failures(user)
        {:ok, rehash_password(user, password)}

      true ->
        if user, do: register_failure(user, ip)
        failed(:invalid_credentials, user, email, ip)
    end
  end

  # A password hashed by another system (`Dwarpal.LegacyHasher`) is replaced by an
  # Argon2 hash once it has been shown to be right. The update only applies if
  # the hash is still the old one, so two sign-ins at once do not fight.
  defp rehash_password(user, password) do
    if User.legacy_hash?(user) do
      new_hash = Argon2.hash_pwd_salt(password)

      {count, _} =
        repo().update_all(
          from(u in User, where: u.id == ^user.id and u.hashed_password == ^user.hashed_password),
          set: [hashed_password: new_hash]
        )

      if count == 1 do
        Audit.log("user.password_rehashed", actor: user)
        %{user | hashed_password: new_hash}
      else
        user
      end
    else
      user
    end
  end

  defp failed(reason, user, email, ip) do
    Telemetry.count([:sign_in, :failure], %{reason: reason, user_id: user && user.id, ip: ip})

    Audit.log("user.sign_in_failed",
      actor: user,
      ip: ip,
      metadata:
        Map.reject(%{reason: reason, email: unknown_email(user, email)}, fn {_, v} ->
          is_nil(v)
        end)
    )

    {:error, reason}
  end

  # A mistyped password in the email box must not end up in the log, so only
  # something shaped like an address is kept, and only when no account matched.
  defp unknown_email(%User{}, _email), do: nil

  defp unknown_email(nil, email) do
    if Regex.match?(~r/^[^@,;\s]+@[^@,;\s]+$/, email), do: String.slice(email, 0, 160)
  end

  @doc "True while password sign-in is paused for the user after repeated failures."
  @spec locked?(User.t()) :: boolean()
  def locked?(%User{locked_until: nil}), do: false
  def locked?(%User{locked_until: until}), do: DateTime.compare(until, DateTime.utc_now()) == :gt

  @doc false
  # Re-authentication shares the sign-in lockout.
  def register_sign_in_failure(%User{} = user, ip \\ nil), do: register_failure(user, ip)

  @doc false
  def clear_sign_in_failures(%User{} = user), do: clear_failures(user)

  @doc "True when a platform operator has suspended the account (AD-02)."
  @spec suspended?(User.t()) :: boolean()
  def suspended?(%User{suspended_at: nil}), do: false
  def suspended?(%User{suspended_at: %DateTime{}}), do: true

  defp register_failure(user, ip) do
    {1, [attempts]} =
      repo().update_all(
        from(u in User, where: u.id == ^user.id, select: u.failed_attempts),
        inc: [failed_attempts: 1]
      )

    if attempts >= Dwarpal.Settings.get("lockout.max_attempts"), do: lock_account(user, ip)
  end

  defp lock_account(user, ip) do
    minutes = Dwarpal.Settings.get("lockout.duration_minutes")
    until = DateTime.utc_now(:second) |> DateTime.add(minutes * 60, :second)

    repo().update_all(from(u in User, where: u.id == ^user.id),
      set: [failed_attempts: 0, locked_until: until]
    )

    Telemetry.count([:account, :locked], %{user_id: user.id, ip: ip})
    Audit.log("user.locked", actor: user, ip: ip, metadata: %{minutes: minutes})
    UserNotifier.deliver_lockout_notice(user, minutes)
  end

  defp clear_failures(%User{failed_attempts: 0, locked_until: nil}), do: :ok

  defp clear_failures(%User{id: id}) do
    repo().update_all(from(u in User, where: u.id == ^id),
      set: [failed_attempts: 0, locked_until: nil]
    )

    :ok
  end

  @doc """
  Emails a sign-in link to the address if it has an account, after the
  `magic_link` rate limit (per IP and per email). Always `:ok` when allowed, so
  the answer does not reveal who has an account.

  Options: `:ip`, `:captcha` (see `Dwarpal.Captcha`) and `:async` (see
  "Sending in the background" in the module documentation). Returns
  `{:error, {:rate_limited, seconds}}` when over the limit and `{:error,
  :captcha}` when the check is needed and fails.
  """
  @spec request_login_link(String.t(), (String.t() -> String.t()), keyword()) ::
          :ok | {:error, {:rate_limited, pos_integer()} | :captcha}
  def request_login_link(email, url_fun, opts \\ []) when is_binary(email) do
    user = get_user_by_email(email)

    with :ok <- RateLimit.check(:magic_link, ip: opts[:ip], email: email),
         :ok <- check_captcha(:login_link, opts, email, user) do
      if user, do: deliver(opts, fn -> deliver_login_instructions(user, url_fun) end)
      :ok
    end
  end

  @doc "Like `request_login_link/3`, for a password reset link (`reset_password` limit)."
  @spec request_password_reset(String.t(), (String.t() -> String.t()), keyword()) ::
          :ok | {:error, {:rate_limited, pos_integer()} | :captcha}
  def request_password_reset(email, url_fun, opts \\ []) when is_binary(email) do
    user = get_user_by_email(email)

    with :ok <- RateLimit.check(:reset_password, ip: opts[:ip], email: email),
         :ok <- check_captcha(:password_reset, opts, email, user) do
      if user,
        do: deliver(opts, fn -> deliver_user_reset_password_instructions(user, url_fun) end)

      :ok
    end
  end

  # Runs `fun`, which sends an email, now or in the background. In the
  # background the caller gets its answer at once, so how long the mail server
  # takes does not show whether an account exists; a failure is logged.
  defp deliver(opts, fun) do
    async? = Keyword.get(opts, :async, Dwarpal.Config.get([:email, :async]))

    if async? do
      Task.Supervisor.start_child(Dwarpal.TaskSupervisor, fn ->
        try do
          case fun.() do
            {:error, reason} ->
              Logger.error("Dwarpal could not send an email: #{inspect(reason)}")

            _ ->
              :ok
          end
        rescue
          error ->
            Logger.error("Dwarpal could not send an email: " <> Exception.message(error))
        end
      end)

      :ok
    else
      fun.()
    end
  end

  @doc """
  Waits until the emails sent in the background (the `:async` option) have gone
  out. For tests, which would otherwise look at the mailbox too early. Returns
  `:ok`, or `:timeout`.
  """
  @spec await_deliveries(timeout()) :: :ok | :timeout
  def await_deliveries(timeout \\ 5_000) do
    deadline = System.monotonic_time(:millisecond) + timeout
    await_until(deadline)
  end

  defp await_until(deadline) do
    cond do
      Task.Supervisor.children(Dwarpal.TaskSupervisor) == [] ->
        :ok

      System.monotonic_time(:millisecond) >= deadline ->
        :timeout

      true ->
        Process.sleep(5)
        await_until(deadline)
    end
  end

  defp check_captcha(action, opts, email, user),
    do: Dwarpal.Captcha.check(action, opts[:captcha], %{ip: opts[:ip], email: email, user: user})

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
  Registers a person from a sign-up form and sends the email they need next.

  The steps of a sign-up screen in one call: the rate limit (the `magic_link`
  one, since an email is sent), the captcha, `register_user/1`, and the
  confirmation email. Returns `{:ok, email}` when an email is on its way, or
  `{:error, changeset}` to show the form errors again.

  With `sign_in: [registration: [quiet: true]]` it never says whether the
  address already has an account. The answer is `{:ok, email}` either way, and
  an address that already has one is sent a sign-in link (or, if its email was
  never verified, a new verification link) instead of an error; the existing
  account and its password are left as they are. Only problems with what was
  typed (a bad email, a short password) come back as errors. The same work is
  done for both, so the time taken does not tell them apart. Without quiet
  mode, an address that is taken is an ordinary form error.

  `url_fun` builds the verification link from its token. In quiet mode the
  option `:login_url_fun` is required too, for the sign-in link sent to an
  existing account.

  Other options: `:ip`, `:captcha` and `:async` (see "Sending in the
  background" in the module documentation). The errors are `{:error, changeset}`,
  `{:error, {:rate_limited, seconds}}` and `{:error, :captcha}`.
  """
  @spec sign_up(map(), (String.t() -> String.t()), keyword()) ::
          {:ok, String.t()}
          | {:error, Ecto.Changeset.t() | :captcha | {:rate_limited, pos_integer()}}
  def sign_up(attrs, url_fun, opts \\ []) when is_map(attrs) and is_function(url_fun, 1) do
    email = attrs |> fetch_attr(:email) |> to_string()

    with :ok <- RateLimit.check(:magic_link, ip: opts[:ip], email: email),
         :ok <- check_captcha(:registration, opts, email, nil) do
      if Dwarpal.Config.get([:sign_in, :registration, :quiet]),
        do: sign_up_quietly(attrs, url_fun, Keyword.fetch!(opts, :login_url_fun), opts),
        else: sign_up_openly(attrs, url_fun, opts)
    end
  end

  @doc """
  Registers a person with just an email and sends them a sign-in link, so they
  never choose a password. The first time they follow the link their email is
  verified and they are signed in (`login_user_by_magic_link/1`); they can add
  a password later under their settings.

  The same checks as `sign_up/3` run first: the `magic_link` rate limit and the
  captcha. It needs magic-link sign-in to be on (`{:error, :disabled}`
  otherwise). Returns `{:ok, email}` when the link is on its way, or
  `{:error, changeset}` for a bad email, or an address that is already taken.

  With `sign_in: [registration: [quiet: true]]` it never says whether the
  address already has an account: the answer is `{:ok, email}` either way and an
  existing account is sent a sign-in link instead.

  `login_url_fun` builds the link from its token. Other options: `:ip`,
  `:captcha` and `:async`.
  """
  @spec sign_up_passwordless(map(), (String.t() -> String.t()), keyword()) ::
          {:ok, String.t()}
          | {:error, Ecto.Changeset.t() | :captcha | :disabled | {:rate_limited, pos_integer()}}
  def sign_up_passwordless(attrs, login_url_fun, opts \\ [])
      when is_map(attrs) and is_function(login_url_fun, 1) do
    email = attrs |> fetch_attr(:email) |> to_string()

    with :ok <- magic_link_enabled(),
         :ok <- RateLimit.check(:magic_link, ip: opts[:ip], email: email),
         :ok <- check_captcha(:registration, opts, email, nil) do
      quiet? = Dwarpal.Config.get([:sign_in, :registration, :quiet])

      changeset =
        User.registration_changeset(%User{}, attrs, password: false, validate_unique: false)

      cond do
        not changeset.valid? ->
          {:error, %{changeset | action: :insert}}

        existing = get_user_by_email(Ecto.Changeset.get_field(changeset, :email)) ->
          if quiet? do
            send_login_link(existing, login_url_fun, opts)
            {:ok, existing.email}
          else
            {:error, taken(changeset)}
          end

        true ->
          register_and_send_link(attrs, login_url_fun, opts, quiet?)
      end
    end
  end

  defp magic_link_enabled do
    if Dwarpal.Config.get([:sign_in, :magic_link, :enabled]), do: :ok, else: {:error, :disabled}
  end

  defp taken(changeset) do
    changeset
    |> Ecto.Changeset.add_error(:email, "has already been taken")
    |> Map.put(:action, :insert)
  end

  defp register_and_send_link(attrs, login_url_fun, opts, quiet?) do
    case %User{}
         |> User.registration_changeset(attrs, password: false)
         |> repo().insert() do
      {:ok, user} ->
        send_login_link(user, login_url_fun, opts)
        {:ok, user.email}

      {:error, %{errors: errors} = failed} ->
        # Someone registered the same address a moment ago.
        existing = Keyword.has_key?(errors, :email) && get_user_by_email(failed.changes.email)

        if quiet? and existing do
          send_login_link(existing, login_url_fun, opts)
          {:ok, existing.email}
        else
          {:error, failed}
        end
    end
  end

  defp send_login_link(user, login_url_fun, opts),
    do: deliver(opts, fn -> deliver_login_instructions(user, login_url_fun) end)

  defp fetch_attr(attrs, key), do: Map.get(attrs, key) || Map.get(attrs, to_string(key))

  defp sign_up_openly(attrs, url_fun, opts) do
    with {:ok, user} <- register_user(attrs),
         :ok <- send_confirmation(user, url_fun, opts) do
      {:ok, user.email}
    end
  end

  # `{:error, reason}` only when the mail went out now and failed; in the
  # background a failure is logged.
  defp send_confirmation(user, url_fun, opts) do
    case deliver(opts, fn -> deliver_user_confirmation_instructions(user, url_fun) end) do
      {:ok, _email} -> :ok
      :ok -> :ok
      {:error, _} = error -> error
    end
  end

  defp sign_up_quietly(attrs, url_fun, login_url_fun, opts) do
    changeset = User.registration_changeset(%User{}, attrs, validate_unique: false)

    cond do
      not changeset.valid? ->
        {:error, %{changeset | action: :insert}}

      existing = get_user_by_email(Ecto.Changeset.get_field(changeset, :email)) ->
        # Hash a password as a new account would, so this takes as long.
        Argon2.hash_pwd_salt(Ecto.Changeset.get_field(changeset, :password) || "x")
        notify_existing(existing, login_url_fun, url_fun, opts)
        {:ok, existing.email}

      true ->
        case repo().insert(changeset) do
          {:ok, user} ->
            send_confirmation(user, url_fun, opts)
            {:ok, user.email}

          {:error, %{errors: errors} = failed} ->
            # Someone registered the same address a moment ago.
            if Keyword.has_key?(errors, :email) and get_user_by_email(changeset.changes.email) do
              user = get_user_by_email(changeset.changes.email)
              notify_existing(user, login_url_fun, url_fun, opts)
              {:ok, user.email}
            else
              {:error, failed}
            end
        end
    end
  end

  # What the owner of the address gets when someone signs up with it.
  defp notify_existing(%User{} = user, login_url_fun, confirm_url_fun, opts) do
    deliver(opts, fn ->
      if confirmed?(user),
        do: deliver_login_instructions(user, login_url_fun),
        else: deliver_user_confirmation_instructions(user, confirm_url_fun)
    end)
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

  @doc "Whom a sign-in invitation is for, without using it up. `nil` if it is no good."
  @spec get_sign_in_invitation(String.t()) :: {User.t(), String.t()} | nil
  def get_sign_in_invitation(token) do
    with {:ok, query} <- UserToken.verify_enable_login_token_query(token),
         {user, %{sent_to: email}} <- repo().one(query) do
      {user, email}
    else
      _ -> nil
    end
  end

  @doc """
  Gives a person added by an admin the address their invitation was sent to
  (`Dwarpal.Members.invite_to_sign_in/4`), verified since they could read it.
  Works once. `{:error, :email_taken}` if an account took the address since.
  """
  @spec enable_sign_in(String.t()) :: {:ok, User.t()} | {:error, :not_found | :email_taken}
  def enable_sign_in(token) do
    with {user, email} <- get_sign_in_invitation(token),
         false <- suspended?(user) do
      claim_address(user, email)
    else
      _ -> {:error, :not_found}
    end
  end

  defp claim_address(user, email) do
    changeset =
      user
      |> Ecto.Changeset.change(
        email: email,
        contact_email: nil,
        confirmed_at: DateTime.utc_now(:second)
      )
      |> Ecto.Changeset.unique_constraint(:email)

    opts = if repo().in_transaction?(), do: [mode: :savepoint], else: []

    case repo().update(changeset, opts) do
      {:ok, user} ->
        repo().delete_all(UserToken.by_user_and_contexts_query(user, ["enable_login"]))
        Dwarpal.Audit.log("user.sign_in_enabled", actor: user)
        {:ok, user}

      {:error, _taken} ->
        {:error, :email_taken}
    end
  end

  # People an admin recorded who now belong to no workspace: nothing can reach
  # them and they can reach nothing.
  @doc false
  def delete_if_orphaned(user_ids \\ nil) do
    query =
      from u in User,
        as: :user,
        where: is_nil(u.email),
        where:
          not exists(
            from m in Dwarpal.Workspaces.Membership,
              where: m.user_id == parent_as(:user).id
          )

    query = if user_ids, do: where(query, [u], u.id in ^user_ids), else: query
    Dwarpal.Tenant.system(fn -> repo().delete_all(query) end)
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
         {user, token_struct} <- repo().one(query),
         false <- suspended?(user),
         false <- Dwarpal.Sso.enforced_for?(user.email) do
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
  are returned so the caller can sign the user in again. API refresh tokens are
  revoked too; personal tokens keep working, so scripts keep running.
  """
  def update_user_password(%User{credential_lock: lock} = user, _current_password, attrs)
      when not is_nil(lock),
      do: refused(user, User.password_changeset(user, attrs), :password)

  def update_user_password(user, current_password, attrs) do
    changeset = User.password_changeset(user, attrs)

    if user.hashed_password && !User.valid_password?(user, current_password) do
      {:error,
       changeset |> Ecto.Changeset.add_error(:current_password, "is not valid") |> to_error()}
    else
      with {:ok, {changed_user, _tokens}} = ok <- update_password_and_revoke(changeset, user) do
        Audit.log("user.password_changed", actor: user)
        notify_password_changed(changed_user)
        ok
      end
    end
  end

  defp to_error(changeset), do: %{changeset | action: :update}

  defp refused(user, changeset, field),
    do:
      {:error,
       changeset
       |> Ecto.Changeset.add_error(field, Dwarpal.Impersonation.refusal(user))
       |> to_error()}

  defp notify_password_changed(%User{} = user) do
    if Dwarpal.Settings.enabled?("email.security_notices.password_change"),
      do: UserNotifier.deliver_password_changed_notice(user)
  end

  defp update_password_and_revoke(changeset, user) do
    Ecto.Multi.new()
    |> Ecto.Multi.update(:user, changeset)
    |> Ecto.Multi.all(:tokens, UserToken.by_user_and_contexts_query(user, :all))
    |> Ecto.Multi.delete_all(:delete_tokens, UserToken.by_user_and_contexts_query(user, :all))
    |> revoke_api_tokens(user, personal: false)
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
  Resets the password. All the user's tokens are revoked, including API refresh
  and personal tokens, which signs them out everywhere and makes the reset link
  single-use.
  """
  def reset_user_password(user, attrs) do
    Ecto.Multi.new()
    |> Ecto.Multi.update(
      :user,
      # Whoever resets the password owns the mailbox, so a lock is lifted too.
      user
      |> User.password_changeset(attrs)
      |> Ecto.Changeset.change(failed_attempts: 0, locked_until: nil)
    )
    |> Ecto.Multi.delete_all(:tokens, UserToken.by_user_and_contexts_query(user, :all))
    |> maybe_drop_unverified_identities(user)
    |> revoke_api_tokens(user, personal: true)
    |> repo().transaction()
    |> case do
      {:ok, %{user: user}} ->
        Audit.log("user.password_reset", actor: user)
        notify_password_changed(user)
        {:ok, user}

      {:error, :user, changeset, _} ->
        {:error, changeset}
    end
  end

  defp revoke_api_tokens(multi, user, opts) do
    Ecto.Multi.run(multi, :api_tokens, fn _repo, _changes ->
      :ok = Dwarpal.ApiTokens.revoke_all_for_user(user, opts)
      {:ok, nil}
    end)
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
      user.credential_lock ->
        refused(user, changeset, :current_password)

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

    with nil <- user.credential_lock,
         {:ok, query} <- UserToken.verify_change_email_token_query(token, context),
         %UserToken{sent_to: new_email} <- repo().one(query),
         {:ok, %{user: user}} <- repo().transaction(update_email_multi(user, new_email)) do
      Dwarpal.Workspaces.after_user_verified(user)
      Audit.log("user.email_changed", actor: user)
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
  def change_user_profile(user, attrs \\ %{}) do
    attrs = if is_map(attrs), do: Dwarpal.Avatars.keep_upload(user, attrs), else: attrs
    User.profile_changeset(user, attrs)
  end

  @doc """
  Updates name, avatar, locale and time zone. An uploaded picture
  (`Dwarpal.Avatars`) is kept when the avatar URL is left empty, and its file is
  deleted when a URL replaces it.
  """
  def update_user_profile(user, attrs) do
    attrs = if is_map(attrs), do: Dwarpal.Avatars.keep_upload(user, attrs), else: attrs

    with {:ok, updated} <- user |> User.profile_changeset(attrs) |> repo().update() do
      if updated.avatar_url != user.avatar_url, do: Dwarpal.Avatars.cleanup(user.avatar_url)
      {:ok, updated}
    end
  end

  @doc """
  Merges `changes` into the user's `metadata` map (see `Dwarpal.Metadata`): your
  app's own small fields. A `nil` value removes a key. The whole map must encode
  to JSON and stay within `Dwarpal.Metadata.max_bytes/0`.

      {:ok, user} = Dwarpal.Accounts.put_user_metadata(user, %{"phone" => "+91 98xxxxxx"})
      user.metadata["phone"]
  """
  @spec put_user_metadata(User.t(), map()) :: {:ok, User.t()} | {:error, Ecto.Changeset.t()}
  def put_user_metadata(%User{} = user, changes) when is_map(changes) do
    Dwarpal.Metadata.update(repo(), user, changes)
  end

  ## Sessions (ID-09)

  @doc """
  Creates a session for the user and returns the raw token to keep in the
  cookie. Only its hash is stored.

  ## Options

    * `:remember_me` - keep the session for `session.remember_me_days` instead
      of `session.ttl_days`.
    * `:user_agent` and `:ip` - shown in the user's list of sessions.
  """
  def generate_user_session_token(%User{} = user, opts \\ []) do
    {raw, user_token} = UserToken.build_session_token(user, opts)
    notify_new_device? = new_device_notice?(user, user_token.user_agent)
    repo().insert!(user_token)

    if notify_new_device? do
      UserNotifier.deliver_new_device_notice(user, %{
        device: Dwarpal.UserAgent.summary(user_token.user_agent),
        ip: user_token.ip
      })
    end

    raw
  end

  # A device is new when the user has no other session with the same user agent.
  # The check runs before the new token is inserted. Off unless the notice is on,
  # and skipped when the user agent is unknown (nothing to compare).
  defp new_device_notice?(%User{} = user, user_agent) do
    Dwarpal.Settings.enabled?("email.security_notices.new_device") and
      is_binary(user_agent) and user_agent != "" and
      not repo().exists?(
        from t in UserToken,
          where: t.user_id == ^user.id and t.context == "session" and t.user_agent == ^user_agent
      )
  end

  @doc """
  The user's sessions that are still valid, newest first, for a "your devices"
  page. Each is a map with `:id`, `:inserted_at`, `:last_used_at` (when the
  session was last seen on a request, falling back to `:inserted_at`),
  `:remember_me`, `:ip`, `:device` (like `"Chrome on macOS"`, or `nil`) and
  `:current?`, true for the session whose raw token is `current_token`.
  """
  @spec list_user_sessions(User.t(), binary() | nil) :: [map()]
  def list_user_sessions(%User{} = user, current_token \\ nil) do
    current = if is_binary(current_token), do: UserToken.hash(current_token)

    for token <- repo().all(UserToken.valid_sessions_query(user)) do
      %{
        id: token.id,
        inserted_at: token.inserted_at,
        last_used_at: token.last_used_at || token.inserted_at,
        remember_me: token.remember_me,
        ip: token.ip,
        device: Dwarpal.UserAgent.summary(token.user_agent),
        current?: token.token == current
      }
    end
  end

  @doc """
  Ends one of the user's sessions by id: signs out that device. Returns
  `{:ok, token}` (pass `[token]` to `Dwarpal.Auth.disconnect_sessions/1` so its
  open pages close), or `:error` when the id is not one of this user's sessions.
  """
  @spec revoke_user_session(User.t(), String.t()) :: {:ok, UserToken.t()} | :error
  def revoke_user_session(%User{id: user_id} = user, id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %UserToken{} = token <-
           repo().one(
             from t in UserToken,
               where: t.id == ^id and t.user_id == ^user_id and t.context == "session"
           ),
         {:ok, token} <- repo().delete(token) do
      Audit.log("user.session_revoked", actor: user)
      {:ok, token}
    else
      _ -> :error
    end
  end

  # How stale a session's `last_used_at` must be before a read refreshes it, so
  # the "your devices" page can show when each session was last active without a
  # write on every authenticated request.
  @session_touch_after_minutes 15

  @doc """
  Ends every session of the user except the one whose raw token is
  `current_token`: "sign out all other devices" while staying signed in here.
  Returns the deleted session tokens (newest first) so their open pages can be
  closed with `Dwarpal.Auth.disconnect_sessions/1`.
  """
  @spec revoke_other_user_sessions(User.t(), binary()) :: [UserToken.t()]
  def revoke_other_user_sessions(%User{id: user_id} = user, current_token)
      when is_binary(current_token) do
    current = UserToken.hash(current_token)

    query =
      from t in UserToken,
        where: t.user_id == ^user_id and t.context == "session" and t.token != ^current

    tokens = repo().all(from t in query, order_by: [desc: t.inserted_at, desc: t.id])
    repo().delete_all(query)
    if tokens != [], do: Audit.log("user.session_revoked", actor: user)
    tokens
  end

  @doc "Gets the user for a session token, or `nil` if it is unknown or expired."
  def get_user_by_session_token(raw) when is_binary(raw) do
    case raw |> UserToken.verify_session_token_query() |> repo().one() do
      # A suspended account (AD-02) is treated as signed out, so any session that
      # outlived the suspension stops working at once.
      {user, _token} when not is_nil(user) and not is_nil(user.suspended_at) ->
        nil

      {user, token} ->
        maybe_touch_session(token)

        Dwarpal.Sso.restrict_session(%{
          user
          | session_id: token.id,
            authenticated_at: token.authenticated_at || token.inserted_at,
            sso_workspace_id: token.sso_workspace_id
        })

      nil ->
        nil
    end
  end

  def get_user_by_session_token(_), do: nil

  defp maybe_touch_session(%UserToken{} = token) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    last = token.last_used_at || token.inserted_at

    if DateTime.diff(now, last, :minute) >= @session_touch_after_minutes do
      repo().update_all(
        from(t in UserToken, where: t.id == ^token.id),
        set: [last_used_at: now]
      )
    end

    :ok
  end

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

  ## Account export and deletion (ID-16)

  @doc """
  A JSON-encodable map of the user's personal data: their account, linked
  sign-in providers and active sessions, plus the host app's own data under
  `"app"` (`c:Dwarpal.Callbacks.export_user_data/1`).
  """
  @spec export_user_data(User.t()) :: map()
  def export_user_data(%User{} = user) do
    %{
      "account" => %{
        "id" => user.id,
        "email" => user.email,
        "name" => user.name,
        "locale" => user.locale,
        "time_zone" => user.time_zone,
        "metadata" => user.metadata,
        "confirmed_at" => user.confirmed_at,
        "created_at" => user.inserted_at,
        "two_factor_enabled" => Dwarpal.TwoFactor.enabled_for?(user)
      },
      "identities" =>
        for identity <- Dwarpal.Identities.list_identities(user) do
          %{"provider" => identity.provider, "created_at" => identity.inserted_at}
        end,
      "sessions" =>
        for session <- list_user_sessions(user) do
          %{
            "device" => session.device,
            "ip" => session.ip,
            "last_active" => session.last_used_at,
            "created_at" => session.inserted_at
          }
        end,
      "app" => Dwarpal.Callbacks.export_user_data(user)
    }
  end

  @doc """
  True when the user has asked to delete their account and the grace window has
  not yet been purged.
  """
  @spec deletion_scheduled?(User.t()) :: boolean()
  def deletion_scheduled?(%User{deletion_scheduled_at: %DateTime{}}), do: true
  def deletion_scheduled?(%User{}), do: false

  @doc """
  Schedules the user's account for deletion after the grace window
  (`account.deletion_grace_days`), during which `cancel_account_deletion/1` can
  still undo it. Signs the user out of every device and returns
  `{:ok, user, revoked_tokens}` (pass the tokens to
  `Dwarpal.Auth.disconnect_sessions/1` so open pages close). Re-requesting
  restarts the window from now.
  """
  @spec request_account_deletion(User.t()) :: {:ok, User.t(), [UserToken.t()]}
  def request_account_deletion(%User{} = user) do
    Dwarpal.Impersonation.forbid!(user)
    days = Dwarpal.Settings.get("account.deletion_grace_days")

    at =
      DateTime.utc_now()
      |> DateTime.add(days * 24 * 60 * 60, :second)
      |> DateTime.truncate(:second)

    {:ok, user} =
      user |> Ecto.Changeset.change(deletion_scheduled_at: at) |> repo().update()

    Audit.log("user.deletion_requested", actor: user)
    tokens = delete_all_user_session_tokens(user)
    {:ok, user, tokens}
  end

  @doc """
  Cancels a scheduled deletion, so the account stays. Returns `{:ok, user}`.
  """
  @spec cancel_account_deletion(User.t()) :: {:ok, User.t()}
  def cancel_account_deletion(%User{} = user) do
    Dwarpal.Impersonation.forbid!(user)

    {:ok, user} =
      user |> Ecto.Changeset.change(deletion_scheduled_at: nil) |> repo().update()

    Audit.log("user.deletion_cancelled", actor: user)
    {:ok, user}
  end

  @doc """
  Purges every account whose grace window has passed: for each, runs the host's
  `c:Dwarpal.Callbacks.delete_user_data/1` and then removes the account,
  cascading its sessions, identities, personal workspace and two-factor rows.
  The host schedules this (there is no built-in scheduler), e.g. a daily job.
  Each account is purged in its own transaction, so one host failure does not
  stop the rest. Returns `{purged, failed}`.
  """
  @spec purge_due_account_deletions() :: {non_neg_integer(), non_neg_integer()}
  def purge_due_account_deletions do
    now = DateTime.utc_now()

    due =
      repo().all(
        from u in User,
          where: not is_nil(u.deletion_scheduled_at) and u.deletion_scheduled_at <= ^now
      )

    Enum.reduce(due, {0, 0}, fn user, {purged, failed} ->
      case purge_account(user) do
        :ok -> {purged + 1, failed}
        {:error, _} -> {purged, failed + 1}
      end
    end)
  end

  defp purge_account(%User{} = user) do
    result =
      repo().transaction(fn ->
        case Dwarpal.Callbacks.delete_user_data(user) do
          :ok ->
            repo().delete!(user)
            Dwarpal.Avatars.cleanup(user.avatar_url)

          {:error, reason} ->
            repo().rollback(reason)
        end
      end)

    case result do
      {:ok, _deleted} ->
        Audit.log("user.deleted")
        :ok

      {:error, reason} ->
        Logger.error("Dwarpal: could not purge account #{user.id}: #{inspect(reason)}")
        {:error, reason}
    end
  end
end
