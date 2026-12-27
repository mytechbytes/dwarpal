defmodule Dwarpal.Identities do
  @moduledoc """
  Sign-in with Google and Microsoft: matching a provider account to a user,
  linking and unlinking (ID-03, ID-04, ID-05).

  Provider claims arrive normalized as a map:

      %{uid: "1234", email: "a@b.com", email_verified: true, name: "A", avatar_url: "https://..."}

  An identity is matched on the provider's `uid`, never on email. When there is
  no identity yet:

    * no user has the email: a user is created. It starts verified only if the
      provider's email claim is trusted.
    * a user has the email, the provider's claim is trusted and the user's email
      is verified: the identity is linked automatically.
    * otherwise the result is `{:needs_link, pending}`. The user must sign in to
      the existing account first; `link_pending/2` then links the identity. This
      stops someone taking over an account with a provider that vouches for an
      email it has not checked.
  """

  import Ecto.Query, warn: false

  alias Dwarpal.Accounts
  alias Dwarpal.Accounts.{Identity, User}

  # A pending link is only honoured shortly after the provider sign-in.
  @pending_ttl_seconds 15 * 60

  defp repo, do: Dwarpal.Config.get(:repo)

  @type provider :: :google | :microsoft
  @type claims :: %{
          required(:uid) => String.t(),
          optional(:email) => String.t() | nil,
          optional(:email_verified) => boolean(),
          optional(:name) => String.t() | nil,
          optional(:avatar_url) => String.t() | nil
        }

  @doc "Identities of a user, oldest first."
  def list_identities(%User{id: user_id}) do
    repo().all(from i in Identity, where: i.user_id == ^user_id, order_by: [asc: i.inserted_at])
  end

  @doc "The user's identity for `provider`, or `nil`."
  def get_identity(%User{id: user_id}, provider) do
    repo().get_by(Identity, user_id: user_id, provider: to_string(provider))
  end

  @doc """
  Signs in with a provider identity.

  Returns:

    * `{:ok, user, :existing}` - the identity was already linked.
    * `{:ok, user, :created}` - a new user was created.
    * `{:ok, user, :linked}` - the identity was linked to a verified account.
    * `{:needs_link, pending}` - sign in to the existing account to link.
    * `{:error, :no_email}` or `{:error, changeset}`.
  """
  @spec sign_in_with_provider(provider(), claims()) ::
          {:ok, User.t(), :existing | :created | :linked}
          | {:needs_link, map()}
          | {:error, :no_email | Ecto.Changeset.t()}
  def sign_in_with_provider(provider, %{uid: uid} = claims) when is_binary(uid) do
    provider = to_string(provider)

    case repo().get_by(Identity, provider: provider, provider_uid: uid) do
      %Identity{} = identity ->
        identity = repo().preload(identity, :user)
        refresh_identity(identity, claims)
        {:ok, identity.user, :existing}

      nil ->
        sign_in_new_identity(provider, claims)
    end
  end

  defp sign_in_new_identity(_provider, %{email: email}) when email in [nil, ""],
    do: {:error, :no_email}

  defp sign_in_new_identity(provider, %{email: email} = claims) do
    case Accounts.get_user_by_email(email) do
      nil ->
        create_user_with_identity(provider, claims)

      %User{} = user ->
        if verified?(claims) and Accounts.confirmed?(user) do
          with {:ok, _identity} <- insert_identity(user, provider, claims),
               do: {:ok, user, :linked}
        else
          {:needs_link, pending(provider, claims)}
        end
    end
  end

  defp create_user_with_identity(provider, claims) do
    verified? = verified?(claims)

    Ecto.Multi.new()
    |> Ecto.Multi.insert(
      :user,
      User.provider_registration_changeset(
        %User{},
        %{email: claims.email, name: claims[:name], avatar_url: claims[:avatar_url]},
        email_verified: verified?
      )
    )
    |> Ecto.Multi.insert(:identity, fn %{user: user} ->
      identity_changeset(user, provider, claims)
    end)
    |> repo().transaction()
    |> case do
      {:ok, %{user: user}} ->
        if Accounts.confirmed?(user), do: Dwarpal.Workspaces.after_user_verified(user)
        {:ok, user, :created}

      {:error, _step, changeset, _changes} ->
        {:error, changeset}
    end
  end

  defp refresh_identity(identity, claims) do
    identity
    |> Identity.changeset(%{email: claims[:email], email_verified: verified?(claims)})
    |> repo().update()
  end

  @doc """
  Links a provider identity to a signed-in user.

  Returns `{:error, :taken}` when the identity belongs to another user and
  `{:error, :already_linked}` when the user already has an identity for this
  provider.
  """
  @spec link_identity(User.t(), provider(), claims()) ::
          {:ok, Identity.t()}
          | {:error,
             :taken | :already_linked | :impersonating | :sso_session | Ecto.Changeset.t()}
  def link_identity(%User{credential_lock: :impersonation}, _provider, %{uid: _}),
    do: {:error, :impersonating}

  def link_identity(%User{credential_lock: :sso}, _provider, %{uid: _}),
    do: {:error, :sso_session}

  def link_identity(%User{} = user, provider, %{uid: _} = claims) do
    provider = to_string(provider)

    case repo().get_by(Identity, provider: provider, provider_uid: claims.uid) do
      %Identity{user_id: user_id} = identity when user_id == user.id -> {:ok, identity}
      %Identity{} -> {:error, :taken}
      nil -> insert_identity(user, provider, claims)
    end
  end

  defp insert_identity(user, provider, claims) do
    case repo().insert(identity_changeset(user, provider, claims)) do
      {:ok, identity} ->
        {:ok, identity}

      {:error, %Ecto.Changeset{} = changeset} ->
        if per_user_provider_conflict?(changeset),
          do: {:error, :already_linked},
          else: {:error, changeset}
    end
  end

  # The unique index on `user_id` and `provider` was hit.
  defp per_user_provider_conflict?(changeset) do
    Enum.any?(changeset.errors, fn
      {:provider, {_message, opts}} ->
        opts[:constraint] == :unique and
          opts[:constraint_name] == "dwarpal_identities_user_id_provider_index"

      _ ->
        false
    end)
  end

  defp identity_changeset(user, provider, claims) do
    %Identity{user_id: user.id}
    |> Identity.changeset(%{
      provider: provider,
      provider_uid: claims.uid,
      email: claims[:email],
      email_verified: verified?(claims)
    })
  end

  @doc """
  Removes a provider identity.

  Refuses with `{:error, :last_sign_in_method}` when it would leave the user
  with no way to sign in: no password, no other identity and magic links off.
  """
  @spec unlink_identity(User.t(), provider()) ::
          :ok | {:error, :not_found | :last_sign_in_method}
  def unlink_identity(%User{} = user, provider) do
    Dwarpal.Impersonation.forbid!(user)

    case get_identity(user, provider) do
      nil ->
        {:error, :not_found}

      identity ->
        if can_unlink?(user, identity) do
          repo().delete!(identity)
          :ok
        else
          {:error, :last_sign_in_method}
        end
    end
  end

  @doc "True when removing `provider` would still leave a way to sign in."
  def can_unlink?(%User{} = user, provider) when is_atom(provider) or is_binary(provider) do
    case get_identity(user, provider) do
      nil -> false
      identity -> can_unlink?(user, identity)
    end
  end

  def can_unlink?(%User{} = user, %Identity{id: id}) do
    others =
      repo().aggregate(from(i in Identity, where: i.user_id == ^user.id and i.id != ^id), :count)

    Dwarpal.Config.get([:sign_in, :magic_link, :enabled]) or
      (user.hashed_password != nil and Dwarpal.Config.get([:sign_in, :password, :enabled])) or
      others > 0
  end

  @doc """
  Links a pending identity after the user signed in to the account it matched.

  The pending identity is checked against the user: it must be recent, its email
  must be the user's email, and the user's email must be verified.
  """
  @spec link_pending(User.t(), map() | nil) :: {:ok, Identity.t()} | {:error, term()}
  def link_pending(_user, nil), do: {:error, :no_pending}

  def link_pending(%User{} = user, %{} = pending) do
    cond do
      expired?(pending) ->
        {:error, :expired}

      not email_matches?(user, pending) ->
        {:error, :email_mismatch}

      not Accounts.confirmed?(user) ->
        {:error, :unconfirmed}

      true ->
        link_identity(user, pending.provider, %{
          uid: pending.uid,
          email: pending.email,
          email_verified: pending.email_verified
        })
    end
  end

  defp pending(provider, claims) do
    %{
      provider: provider,
      uid: claims.uid,
      email: claims.email,
      email_verified: verified?(claims),
      at: System.system_time(:second)
    }
  end

  defp expired?(%{at: at}), do: System.system_time(:second) - at > @pending_ttl_seconds
  defp expired?(_), do: true

  defp email_matches?(%User{email: email}, %{email: pending_email}) when is_binary(pending_email),
    do: String.downcase(email) == String.downcase(pending_email)

  defp email_matches?(_user, _pending), do: false

  defp verified?(claims), do: Map.get(claims, :email_verified, false) == true
end
