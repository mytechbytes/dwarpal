defmodule Dwarpal.Import do
  @moduledoc """
  Brings users from another system into Dwarpal, with their password hashes,
  provider sign-ins and a personal workspace if the app uses them.

  A one-off script reads the old users and calls `users/2`:

      rows =
        for u <- OldApp.Repo.all(OldApp.User) do
          %{
            external_id: u.id,
            email: u.email,
            hashed_password: u.hashed_password,
            confirmed_at: u.confirmed_at,
            name: u.name,
            avatar_url: u.avatar_url,
            locale: "en-IN",
            inserted_at: u.inserted_at,
            identities:
              Enum.reject(
                [
                  u.google_uid && %{provider: :google, uid: u.google_uid, email_verified: true}
                ],
                &is_nil/1
              )
          }
        end

      %{imported: n, ids: ids} = Dwarpal.Import.users(rows)

  `ids` maps each `external_id` to the new user id, so the script can point the
  app's own tables at the new users.

  ## What a row holds

  | Key | |
  | --- | --- |
  | `:email` | required |
  | `:external_id` | anything; returned in `ids` and in failures |
  | `:hashed_password` | `nil`, an Argon2 hash, or a hash that `sign_in.password.legacy_hasher` handles (see `Dwarpal.LegacyHasher`) |
  | `:confirmed_at` | when the email was verified, or `nil` |
  | `:name`, `:avatar_url` | |
  | `:locale`, `:time_zone` | the defaults in `profile` when missing or not in the allowed list |
  | `:inserted_at` | kept, if given |
  | `:platform_roles` | names from `config :dwarpal, :platform_roles` |
  | `:identities` | a list of `%{provider: :google \\| :microsoft, uid: ..., email: ..., email_verified: ...}` |

  Keys may be atoms or strings.

  ## What it does

  A row whose email already has an account is skipped, not changed, and still
  appears in `ids`, so running the script again after a failure is safe. Each
  row is its own transaction: a bad row is reported in `failed` and the rest
  go on. A person with a verified email gets a personal workspace when the app
  uses them (`Dwarpal.Tenancy`), as when they verify their email; the
  `workspace_created` callback runs. No email is sent.

  Run it with `dry_run: true` first. It checks every row the same way and
  writes nothing, so the counts and the failures are what a real run would give.
  Imported accounts are not locked and have no sessions: people sign in with
  their old password (re-hashed by the first sign-in), a link, or a provider.
  """

  alias Dwarpal.Accounts.{Identity, User}
  alias Dwarpal.{LegacyHasher, Permissions}

  @type failure :: %{
          index: non_neg_integer(),
          external_id: term(),
          email: String.t() | nil,
          reason: term()
        }

  @type result :: %{
          imported: non_neg_integer(),
          skipped: non_neg_integer(),
          failed: [failure()],
          ids: %{optional(term()) => String.t()}
        }

  defp repo, do: Dwarpal.Config.get(:repo)

  @doc """
  Imports `rows`. Options: `:dry_run` (default `false`).

  Returns `%{imported: n, skipped: n, failed: [...], ids: %{external_id => user_id}}`.
  Under `dry_run`, `imported` counts the accounts that would be made and `ids`
  has only the accounts that already exist.
  """
  @spec users(Enumerable.t(), keyword()) :: result()
  def users(rows, opts \\ []) do
    dry_run? = Keyword.get(opts, :dry_run, false)
    start = %{imported: 0, skipped: 0, failed: [], ids: %{}}

    rows
    |> Enum.with_index()
    |> Enum.reduce(start, fn {row, index}, acc ->
      row = Map.new(row, fn {key, value} -> {to_string(key), value} end)
      external_id = row["external_id"]

      case import_row(row, dry_run?) do
        {:imported, user} -> acc |> bump(:imported) |> put_id(external_id, user)
        :would_import -> bump(acc, :imported)
        {:skipped, user} -> acc |> bump(:skipped) |> put_id(external_id, user)
        {:error, reason} -> fail(acc, index, row, reason)
      end
    end)
    |> Map.update!(:failed, &Enum.reverse/1)
  end

  defp bump(acc, key), do: Map.update!(acc, key, &(&1 + 1))

  defp put_id(acc, nil, _user), do: acc
  defp put_id(acc, external_id, user), do: put_in(acc, [:ids, external_id], user.id)

  defp fail(acc, index, row, reason) do
    failure = %{
      index: index,
      external_id: row["external_id"],
      email: row["email"],
      reason: reason
    }

    Map.update!(acc, :failed, &[failure | &1])
  end

  defp import_row(row, dry_run?) do
    with {:ok, email} <- fetch_email(row),
         :new <- existing(email),
         {:ok, changeset} <- user_changeset(row),
         {:ok, identities} <- identity_attrs(row),
         :ok <- check_hash(row) do
      if dry_run?, do: :would_import, else: insert(changeset, identities)
    else
      {:skipped, _user} = skipped -> skipped
      {:error, _reason} = error -> error
    end
  end

  defp fetch_email(%{"email" => email}) when is_binary(email) and email != "", do: {:ok, email}
  defp fetch_email(_row), do: {:error, :missing_email}

  defp existing(email) do
    case Dwarpal.Accounts.get_user_by_email(email) do
      nil -> :new
      user -> {:skipped, user}
    end
  end

  defp user_changeset(row) do
    attrs = Map.take(row, ~w(email name avatar_url locale time_zone confirmed_at))
    profile = Dwarpal.Config.get(:profile)

    attrs =
      attrs
      |> keep_valid("locale", &(&1 in profile[:locales]))
      |> keep_valid("time_zone", &Dwarpal.Config.Schema.valid_time_zone?/1)

    changeset =
      %User{}
      |> User.import_changeset(attrs)
      |> put_platform_roles(row["platform_roles"])
      |> put_hash(row["hashed_password"])
      |> put_timestamps(row)

    if changeset.valid?, do: {:ok, changeset}, else: {:error, {:invalid, errors(changeset)}}
  end

  # A locale or time zone that is not allowed falls back to the default.
  defp keep_valid(attrs, field, ok?) do
    case Map.fetch(attrs, field) do
      {:ok, value} -> if ok?.(value), do: attrs, else: Map.delete(attrs, field)
      :error -> attrs
    end
  end

  defp put_platform_roles(changeset, nil), do: changeset

  defp put_platform_roles(changeset, roles) when is_list(roles) do
    roles = Enum.map(roles, &to_string/1)

    case roles -- Permissions.platform_role_names() do
      [] ->
        Ecto.Changeset.put_change(changeset, :platform_roles, Enum.uniq(roles))

      unknown ->
        Ecto.Changeset.add_error(
          changeset,
          :platform_roles,
          "unknown: #{Enum.join(unknown, ", ")}"
        )
    end
  end

  defp put_platform_roles(changeset, _other),
    do: Ecto.Changeset.add_error(changeset, :platform_roles, "must be a list")

  defp put_hash(changeset, nil), do: changeset

  defp put_hash(changeset, hash) when is_binary(hash),
    do: Ecto.Changeset.put_change(changeset, :hashed_password, hash)

  defp put_hash(changeset, _other),
    do: Ecto.Changeset.add_error(changeset, :hashed_password, "must be a string")

  defp put_timestamps(changeset, row) do
    case row["inserted_at"] do
      %DateTime{} = at ->
        at = DateTime.truncate(at, :second)

        changeset
        |> Ecto.Changeset.put_change(:inserted_at, at)
        |> Ecto.Changeset.put_change(:updated_at, at)

      %NaiveDateTime{} = at ->
        put_timestamps(changeset, %{"inserted_at" => DateTime.from_naive!(at, "Etc/UTC")})

      _ ->
        changeset
    end
  end

  defp check_hash(%{"hashed_password" => hash}) when is_binary(hash) do
    if LegacyHasher.argon2?(hash) or LegacyHasher.legacy?(hash),
      do: :ok,
      else: {:error, :unknown_password_hash}
  end

  defp check_hash(_row), do: :ok

  defp identity_attrs(row) do
    row
    |> Map.get("identities", [])
    |> Enum.reduce_while({:ok, []}, fn identity, {:ok, acc} ->
      identity = Map.new(identity, fn {key, value} -> {to_string(key), value} end)

      attrs = %{
        provider: to_string(identity["provider"]),
        provider_uid: to_string(identity["uid"]),
        email: identity["email"],
        email_verified: identity["email_verified"] == true
      }

      changeset = Identity.changeset(%Identity{}, attrs)

      if changeset.valid?,
        do: {:cont, {:ok, [attrs | acc]}},
        else: {:halt, {:error, {:invalid_identity, errors(changeset)}}}
    end)
    |> case do
      {:ok, list} -> {:ok, Enum.reverse(list)}
      error -> error
    end
  end

  defp insert(changeset, identities) do
    result =
      repo().transaction(fn ->
        with {:ok, user} <- repo().insert(changeset),
             :ok <- insert_identities(user, identities) do
          user
        else
          {:error, reason} -> repo().rollback(reason)
        end
      end)

    case result do
      {:ok, user} ->
        if Dwarpal.Accounts.confirmed?(user), do: Dwarpal.Workspaces.after_user_verified(user)
        {:imported, user}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:error, {:invalid, errors(changeset)}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp insert_identities(user, identities) do
    Enum.reduce_while(identities, :ok, fn attrs, :ok ->
      changeset = Identity.changeset(%Identity{user_id: user.id}, attrs)

      case repo().insert(changeset) do
        {:ok, _identity} -> {:cont, :ok}
        {:error, changeset} -> {:halt, {:error, {:identity_taken, errors(changeset)}}}
      end
    end)
  end

  defp errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Enum.reduce(opts, message, fn {key, value}, acc ->
        String.replace(acc, "%{#{key}}", to_string(value))
      end)
    end)
  end
end
