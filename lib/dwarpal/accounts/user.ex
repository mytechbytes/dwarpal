defmodule Dwarpal.Accounts.User do
  @moduledoc """
  One person, one account, across all workspaces and apps.

  A user can sign in several ways. `hashed_password` is `nil` for accounts that
  only use a magic link or a social sign-in.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}

  # Longest password accepted. Argon2 has no limit of its own, so this only
  # stops very large inputs from being hashed.
  @max_password_length 256

  schema "dwarpal_users" do
    field :email, :string
    field :password, :string, virtual: true, redact: true
    field :hashed_password, :string, redact: true
    field :confirmed_at, :utc_datetime
    field :name, :string
    field :avatar_url, :string
    field :locale, :string
    # `nil` follows the workspace (see `Dwarpal.TimeZones.for_scope/1`).
    field :time_zone, :string
    # Where to reach someone who has no sign-in address of their own.
    field :contact_email, :string
    field :last_workspace_id, :binary_id
    field :platform_roles, {:array, :string}, default: []
    field :failed_attempts, :integer, default: 0
    field :locked_until, :utc_datetime
    field :suspended_at, :utc_datetime
    # Free-form map for the host app (`Dwarpal.Metadata`). Never read by Dwarpal.
    field :metadata, :map, default: %{}
    field :deletion_scheduled_at, :utc_datetime
    # About the session this user was loaded from, never stored on the user.
    field :session_id, :binary_id, virtual: true
    field :authenticated_at, :utc_datetime, virtual: true
    field :sso_workspace_id, :binary_id, virtual: true
    # True while an operator is viewing the app as this person (AD-03).
    # Why this session may not change how the person signs in, if it may not.
    field :credential_lock, Ecto.Enum, values: [:impersonation, :sso], virtual: true
    # The only workspace a single sign-on session may open, or nil for all.
    field :sso_limited_to, :binary_id, virtual: true

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset for registering. Requires a password when password sign-in is
  enabled.

  ## Options

    * `:validate_unique` - check the email against the database. Defaults to
      `true`.
    * `:password` - set to `false` to register without a password (the person
      signs in by an emailed link). Defaults to `true`.
  """
  def registration_changeset(user, attrs, opts \\ []) do
    password_enabled? =
      Dwarpal.Config.get([:sign_in, :password, :enabled]) and Keyword.get(opts, :password, true)

    profile = Dwarpal.Config.get(:profile)

    user
    |> cast(attrs, [:email, :password, :name, :locale, :time_zone])
    |> put_defaults(profile)
    |> validate_locale_and_time_zone()
    |> validate_email(opts)
    |> then(fn changeset ->
      if password_enabled?,
        do: validate_password(changeset, opts),
        else: delete_change(changeset, :password)
    end)
    |> validate_length(:name, max: 100)
  end

  defp put_defaults(changeset, profile),
    do: put_default(changeset, :locale, profile[:default_locale])

  defp put_default(changeset, field, value) do
    if get_field(changeset, field), do: changeset, else: put_change(changeset, field, value)
  end

  @doc """
  Changeset for an account created by signing in with a provider. There is no
  password. The email counts as verified only when the provider's claim is
  trusted (`:email_verified`).
  """
  def provider_registration_changeset(user, attrs, opts \\ []) do
    profile = Dwarpal.Config.get(:profile)

    user
    |> cast(attrs, [:email, :name, :avatar_url])
    |> put_defaults(profile)
    |> validate_email(opts)
    |> validate_length(:name, max: 100)
    |> drop_invalid_avatar()
    |> then(fn changeset ->
      if Keyword.get(opts, :email_verified, false),
        do: put_change(changeset, :confirmed_at, DateTime.utc_now(:second)),
        else: changeset
    end)
  end

  # A provider's picture is a convenience: an odd value is dropped, not an error.
  defp drop_invalid_avatar(changeset) do
    case get_change(changeset, :avatar_url) do
      nil -> changeset
      url -> if valid_avatar?(url), do: changeset, else: delete_change(changeset, :avatar_url)
    end
  end

  defp valid_avatar?(url), do: Regex.match?(~r{^https?://}, url) and byte_size(url) <= 2048

  @doc """
  Changeset for a user brought in from another system (`Dwarpal.Import`). The
  password hash is set by the caller, so there is no password to validate; the
  email must still look like one and be free.
  """
  def import_changeset(user, attrs) do
    profile = Dwarpal.Config.get(:profile)

    user
    |> cast(attrs, [:email, :name, :avatar_url, :locale, :time_zone, :confirmed_at])
    |> put_defaults(profile)
    |> validate_email(validate_unique: false)
    |> validate_length(:name, max: 100)
    |> drop_invalid_avatar()
    |> unique_constraint(:email)
  end

  @doc "Changeset for changing the email address."
  def email_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:email])
    |> validate_email(opts)
    |> case do
      %{changes: %{email: _}} = changeset -> changeset
      changeset -> add_error(changeset, :email, "did not change")
    end
  end

  @doc """
  Changeset for setting or changing the password.

  ## Options

    * `:hash_password` - hash the password. Defaults to `true`. Pass `false`
      to validate live while typing.
  """
  def password_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:password])
    |> validate_confirmation(:password, message: "does not match password")
    |> validate_password(opts)
  end

  @doc """
  True when the account has an address to sign in with. A person added by an
  admin (`Dwarpal.Members.create_person/2`) has none until they accept the
  invitation to sign in.
  """
  @spec can_sign_in?(%__MODULE__{}) :: boolean()
  def can_sign_in?(%__MODULE__{email: email}), do: is_binary(email)

  @doc "How to refer to someone: their address, else their contact address or name."
  @spec label(%__MODULE__{}) :: String.t()
  def label(%__MODULE__{email: email, contact_email: contact, name: name}),
    do: email || contact || name || ""

  @doc false
  # Someone recorded by an admin: a name, and perhaps where to reach them.
  def person_changeset(user, attrs) do
    user
    |> cast(attrs, [:name, :contact_email])
    |> update_change(:name, &String.trim/1)
    |> validate_required([:name])
    |> validate_length(:name, max: 100)
    |> validate_format(:contact_email, ~r/^[^@,;\s]+@[^@,;\s]+$/,
      message: "must have the @ sign and no spaces"
    )
    |> validate_length(:contact_email, max: 160)
    |> put_defaults(Dwarpal.Config.get(:profile))
  end

  @doc "Changeset for the profile: name, avatar, locale and time zone (ID-15)."
  def profile_changeset(user, attrs) do
    user
    |> cast(attrs, [:name, :avatar_url, :locale, :time_zone])
    |> validate_length(:name, max: 100)
    |> validate_length(:avatar_url, max: 2048)
    |> validate_format(:avatar_url, ~r{^https?://}, message: "must be an http or https URL")
    |> validate_required([:locale])
    |> validate_locale_and_time_zone()
  end

  defp validate_locale_and_time_zone(changeset) do
    locales = Dwarpal.Config.get([:profile, :locales])

    changeset
    |> validate_inclusion(:locale, locales)
    |> Dwarpal.TimeZones.validate_time_zone()
  end

  @doc """
  True when the user's hash is a legacy one that `Dwarpal.LegacyHasher` is set
  up to check, so it should be replaced by an Argon2 hash after a good sign-in.
  """
  def legacy_hash?(%__MODULE__{hashed_password: hash}), do: Dwarpal.LegacyHasher.legacy?(hash)
  def legacy_hash?(_user), do: false

  @doc "Marks the email as verified."
  def confirm_changeset(user) do
    now = DateTime.utc_now(:second)
    change(user, confirmed_at: now)
  end

  @doc """
  Verifies a password. Always does the same hashing work, so a missing user
  cannot be told apart from a wrong password by timing.
  """
  def valid_password?(%__MODULE__{hashed_password: hash}, password)
      when is_binary(hash) and is_binary(password) and byte_size(password) > 0 do
    cond do
      Dwarpal.LegacyHasher.argon2?(hash) ->
        Argon2.verify_pass(password, hash)

      Dwarpal.LegacyHasher.legacy?(hash) ->
        Dwarpal.LegacyHasher.verify(password, hash)

      true ->
        # A hash nothing here understands: spend the same time, and refuse.
        Argon2.no_user_verify()
        false
    end
  end

  def valid_password?(_user, _password) do
    Argon2.no_user_verify()
    false
  end

  defp validate_email(changeset, opts) do
    changeset
    |> validate_required([:email])
    |> validate_format(:email, ~r/^[^@,;\s]+@[^@,;\s]+$/,
      message: "must have the @ sign and no spaces"
    )
    |> validate_length(:email, max: 160)
    |> maybe_validate_unique_email(opts)
  end

  defp maybe_validate_unique_email(changeset, opts) do
    # The database constraint is always declared; the extra query is optional.
    changeset =
      if Keyword.get(opts, :validate_unique, true),
        do: unsafe_validate_unique(changeset, :email, Dwarpal.Config.get(:repo)),
        else: changeset

    unique_constraint(changeset, :email)
  end

  defp validate_password(changeset, opts) do
    min = Dwarpal.Config.get([:sign_in, :password, :min_length])

    changeset
    |> validate_required([:password])
    |> validate_length(:password, min: min, max: @max_password_length)
    |> maybe_hash_password(opts)
  end

  defp maybe_hash_password(changeset, opts) do
    hash? = Keyword.get(opts, :hash_password, true)
    password = get_change(changeset, :password)

    if hash? && password && changeset.valid? do
      changeset
      |> put_change(:hashed_password, Argon2.hash_pwd_salt(password))
      |> delete_change(:password)
    else
      changeset
    end
  end
end
