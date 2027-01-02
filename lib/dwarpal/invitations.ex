defmodule Dwarpal.Invitations do
  @moduledoc """
  Inviting people to a workspace by email (IN-01, IN-02).

  An invitation names an email address and the roles the person will get. The
  email holds a single-use link (the token is stored hashed). It expires after
  `invitations.ttl_days` (7 by default) and can be resent or revoked.

  ## Who can invite

  Inviting, resending, revoking and listing need the `members:manage`
  permission. Nobody can invite with roles beyond their own permissions: an
  admin cannot invite an owner. Both are checked against the roles saved now,
  not the ones in a stale scope.

  ## Accepting

  Only an account whose **verified** email matches the invited address can
  accept, so a forwarded or leaked link is no use to someone else. This holds
  for every sign-in method, because Google and Microsoft accounts also carry a
  verified email.

    * Someone with an account signs in and calls `accept/2`.
    * Someone new calls `register_and_accept/2`. Following the link proves they
      own the inbox, so the account is created verified.

  Opening the link is not enough by itself: `get_by_token/1` only shows what the
  invitation is for.
  """

  import Ecto.Query, warn: false

  alias Dwarpal.Accounts.{User, UserNotifier}

  alias Dwarpal.{
    Accounts,
    Audit,
    Callbacks,
    Members,
    Permissions,
    Plans,
    Query,
    RateLimit,
    Scope,
    Tenant
  }

  alias Dwarpal.Invitations.Invitation
  alias Dwarpal.Workspaces.Membership

  @type error ::
          :forbidden
          | :invalid_email
          | :already_member
          | :unknown_role
          | :roles_required
          | :not_found
          | :not_open
          | :duplicate
          | :seat_limit
          | {:rate_limited, pos_integer()}
          | {:delivery_failed, term()}

  defp repo, do: Dwarpal.Config.get(:repo)

  ## Sending

  @doc """
  Invites `email` with `roles` and emails the link. `url_fun` turns the token
  into the link, for example `&url(~p"/invitations/\#{&1}")`.

  An address that already has an open invitation is invited again: the old link
  stops working and a new one is sent, with a fresh expiry.
  """
  @spec invite(Scope.t(), String.t(), [String.t()], (String.t() -> String.t())) ::
          {:ok, Invitation.t()} | {:error, error()}
  def invite(%Scope{} = scope, email, roles, url_fun) when is_function(url_fun, 1) do
    workspace_id = Query.workspace_id!(scope)

    with {:ok, email} <- normalize_email(email),
         {:ok, roles} <- Members.validate_roles(scope, roles),
         :ok <- Members.check_grant(scope, roles),
         :ok <- ensure_not_member(scope, email),
         :ok <- rate_limit(scope, workspace_id) do
      insert_and_deliver(scope, workspace_id, email, roles, url_fun)
    end
  end

  @doc """
  Invites many people from a CSV (IN-03). One invitation per line, the email
  first and the roles after it, for example:

      alice@example.com,admin
      bob@example.com,manager,viewer

  A header line (a first cell of `email`) is skipped. Blank lines are ignored.
  The number of rows may not exceed `invitations.max_bulk_rows` (a runtime
  setting, 100 by default); over it nothing is sent.

  Returns `{:ok, results}`, a per-row report in file order — each a map with
  `:line`, `:email` (as written) and `:result` (`{:ok, invitation}` or
  `{:error, reason}`, including `:duplicate` for an address repeated in the
  file). A bad row never stops the others. Whole-batch failures are
  `{:error, :forbidden}` (not a manager), `{:error, :no_rows}`,
  `{:error, {:too_many_rows, max}}` and `{:error, {:rate_limited, seconds}}`.
  """
  @type row_result :: %{
          line: pos_integer(),
          email: String.t(),
          result: {:ok, Invitation.t()} | {:error, error()}
        }
  @spec bulk_invite(Scope.t(), String.t(), (String.t() -> String.t())) ::
          {:ok, [row_result()]}
          | {:error,
             :forbidden
             | :no_rows
             | {:too_many_rows, pos_integer()}
             | {:rate_limited, pos_integer()}}
  def bulk_invite(%Scope{} = scope, csv, url_fun)
      when is_binary(csv) and is_function(url_fun, 1),
      do: invite_rows(scope, parse_csv(csv), url_fun)

  @doc false
  # Rows as `{line, email, roles}`, for a CSV or a file already read.
  def invite_rows(%Scope{} = scope, rows, url_fun) when is_function(url_fun, 1) do
    workspace_id = Query.workspace_id!(scope)
    # A workspace may lower the app's limit, not raise it.
    max =
      min(
        Dwarpal.Settings.get("invitations.max_bulk_rows", scope),
        Dwarpal.Settings.get("invitations.max_bulk_rows")
      )

    cond do
      rows == [] ->
        {:error, :no_rows}

      length(rows) > max ->
        {:error, {:too_many_rows, max}}

      true ->
        with :ok <- Members.check_grant(scope, []),
             :ok <- rate_limit(scope, workspace_id) do
          {results, _seen} =
            Enum.map_reduce(rows, MapSet.new(), fn {line, raw_email, roles}, seen ->
              {result, seen} = invite_row(scope, workspace_id, raw_email, roles, url_fun, seen)
              {%{line: line, email: raw_email, result: result}, seen}
            end)

          {:ok, results}
        end
    end
  end

  # One CSV row: skip a repeat of an address already seen in this file, else run
  # the same checks as invite/4 (minus the per-row rate limit).
  defp invite_row(scope, workspace_id, raw_email, roles, url_fun, seen) do
    case normalize_email(raw_email) do
      {:error, reason} ->
        {{:error, reason}, seen}

      {:ok, email} ->
        if MapSet.member?(seen, email) do
          {{:error, :duplicate}, seen}
        else
          result =
            with {:ok, roles} <- Members.validate_roles(scope, roles),
                 :ok <- Members.check_grant(scope, roles),
                 :ok <- ensure_not_member(scope, email),
                 :ok <- RateLimit.check(:bulk_invite, workspace: workspace_id) do
              insert_and_deliver(scope, workspace_id, email, roles, url_fun)
            end

          {result, MapSet.put(seen, email)}
        end
    end
  end

  # Upserts the invitation and emails the link. The email is already normalized
  # and the roles validated and allowed.
  defp insert_and_deliver(scope, workspace_id, email, roles, url_fun) do
    {token, hash} = Invitation.build_token()

    attrs = %{
      workspace_id: workspace_id,
      email: email,
      roles: roles,
      token_hash: hash,
      invited_by_id: scope.user && scope.user.id,
      expires_at: expiry()
    }

    result =
      Tenant.transaction(scope, fn ->
        # The seat gate and the insert share one transaction, so a check cannot
        # go stale before the row lands. Counting members plus open invitations
        # (this email excluded) means re-inviting someone takes no new seat.
        case Plans.check_seat(workspace_id, email) do
          :ok ->
            # One statement, so two invites at once cannot both insert.
            repo().insert!(
              struct!(Invitation, attrs),
              on_conflict:
                {:replace, [:roles, :token_hash, :invited_by_id, :expires_at, :updated_at]},
              conflict_target:
                {:unsafe_fragment,
                 "(workspace_id, email) WHERE accepted_at IS NULL AND revoked_at IS NULL"},
              returning: true
            )

          {:error, reason} ->
            repo().rollback(reason)
        end
      end)

    case result do
      {:ok, invitation} ->
        audit("invitation.sent", scope, invitation)
        deliver(invitation, scope, token, url_fun)

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Lines to {line_number, email_cell, [role_cells]}, keeping file line numbers,
  # dropping blank lines and an optional `email,...` header.
  defp parse_csv(csv) do
    csv
    |> String.split(~r/\r\n|\r|\n/)
    |> Enum.with_index(1)
    |> Enum.reject(fn {line, _n} -> String.trim(line) == "" end)
    |> drop_header()
    |> Enum.map(fn {line, n} ->
      [email | roles] = line |> String.split(",") |> Enum.map(&String.trim/1)
      {n, email, Enum.reject(roles, &(&1 == ""))}
    end)
  end

  defp drop_header([{line, _n} | rest] = rows) do
    first = line |> String.split(",") |> List.first() |> String.trim() |> String.downcase()
    if first == "email", do: rest, else: rows
  end

  defp drop_header([]), do: []

  @doc "Sends an open invitation again, with a new link and expiry."
  @spec resend(Scope.t(), Ecto.UUID.t(), (String.t() -> String.t())) ::
          {:ok, Invitation.t()} | {:error, error()}
  def resend(%Scope{} = scope, id, url_fun) when is_function(url_fun, 1) do
    with {:ok, invitation} <- fetch_open(scope, id),
         :ok <- Members.check_grant(scope, invitation.roles),
         :ok <- rate_limit(scope, invitation.workspace_id) do
      {token, hash} = Invitation.build_token()

      {:ok, invitation} =
        Tenant.transaction(scope, fn ->
          invitation
          |> Ecto.Changeset.change(token_hash: hash, expires_at: expiry())
          |> repo().update!()
        end)

      audit("invitation.resent", scope, invitation)
      deliver(invitation, scope, token, url_fun)
    end
  end

  @doc "Cancels an open invitation. Its link stops working."
  @spec revoke(Scope.t(), Ecto.UUID.t()) :: {:ok, Invitation.t()} | {:error, error()}
  def revoke(%Scope{} = scope, id) do
    with {:ok, invitation} <- fetch_open(scope, id),
         :ok <- Members.check_grant(scope, invitation.roles) do
      with {:ok, revoked} = ok <-
             Tenant.transaction(scope, fn ->
               invitation
               |> Ecto.Changeset.change(revoked_at: now())
               |> repo().update!()
             end) do
        audit("invitation.revoked", scope, revoked)
        ok
      end
    end
  end

  defp audit(action, scope, invitation) do
    Audit.log(action,
      workspace: invitation.workspace_id,
      actor: scope.user,
      metadata: %{invitation_id: invitation.id, email: invitation.email, roles: invitation.roles}
    )
  end

  # Invites send email, so each person, and each workspace, may only send so many.
  defp rate_limit(scope, workspace_id),
    do: RateLimit.check(:invite, user: scope.user && scope.user.id, workspace: workspace_id)

  @doc """
  The workspace's invitations that are still open (pending or expired), newest
  first, with who sent each.
  """
  @spec list(Scope.t()) :: {:ok, [Invitation.t()]} | {:error, :forbidden}
  def list(%Scope{} = scope) do
    Query.workspace_id!(scope)

    with :ok <- Members.check_grant(scope, []) do
      Tenant.transaction(scope, fn ->
        Invitation
        |> Query.scoped(scope)
        |> where([i], is_nil(i.accepted_at) and is_nil(i.revoked_at))
        |> order_by([i], desc: i.inserted_at, desc: i.id)
        |> preload(:invited_by)
        |> repo().all()
      end)
    end
  end

  defp fetch_open(scope, id) do
    Query.workspace_id!(scope)

    with {:ok, id} <- Ecto.UUID.cast(id),
         :ok <- Members.check_grant(scope, []),
         {:ok, %Invitation{} = invitation} <-
           Tenant.transaction(scope, fn ->
             Invitation
             |> Query.scoped(scope)
             |> where([i], i.id == ^id and is_nil(i.accepted_at) and is_nil(i.revoked_at))
             |> repo().one()
           end) do
      {:ok, invitation}
    else
      :error -> {:error, :not_found}
      {:ok, nil} -> {:error, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  defp deliver(invitation, scope, token, url_fun) do
    case UserNotifier.deliver_invitation(
           invitation.email,
           scope.workspace,
           scope.user,
           url_fun.(token),
           invitation.expires_at
         ) do
      {:ok, _email} -> {:ok, invitation}
      {:error, reason} -> {:error, {:delivery_failed, reason}}
    end
  end

  ## Looking up and accepting

  @doc """
  Finds the invitation a link belongs to, with its workspace. Use
  `Dwarpal.Invitations.Invitation.status/1` to see whether it can still be
  accepted. Returns `:error` for a token that matches nothing.

  This only reads: it does not accept anything, and the page showing it should
  not reveal more than the workspace name and the invited address.
  """
  @spec get_by_token(term()) :: {:ok, Invitation.t()} | :error
  def get_by_token(token) do
    with {:ok, hash} <- Invitation.hash_token(token),
         %Invitation{} = invitation <-
           Tenant.system(fn ->
             Invitation
             |> where([i], i.token_hash == ^hash)
             |> preload(:workspace)
             |> repo().one()
           end) do
      {:ok, invitation}
    else
      _ -> :error
    end
  end

  @doc """
  Accepts an invitation as `user`, who must be signed in with a **verified**
  email equal to the invited address. Creates the membership with the invited
  roles. An invitation works once.

  Errors: `:not_found`, `:expired`, `:revoked`, `:accepted`, `:unconfirmed`,
  `:email_mismatch`, `:already_member`, `:unknown_role`.
  """
  @spec accept(User.t(), String.t()) ::
          {:ok, Membership.t()}
          | {:error,
             :not_found
             | :expired
             | :revoked
             | :accepted
             | :unconfirmed
             | :email_mismatch
             | :already_member
             | :unknown_role}
  def accept(%User{} = user, token) do
    case Invitation.hash_token(token) do
      {:ok, hash} -> accept_by_hash(user, hash)
      :error -> {:error, :not_found}
    end
  end

  defp accept_by_hash(user, hash) do
    # Every check runs before the first write, so a refusal changes nothing and
    # needs no rollback; a failed write raises and rolls everything back.
    {:ok, result} =
      Tenant.system(fn -> repo().transaction(fn -> do_accept(user, hash) end) end)

    case result do
      {:ok, {membership, workspace}} ->
        Audit.log("invitation.accepted",
          workspace: workspace,
          actor: user,
          metadata: %{roles: membership.roles}
        )

        Callbacks.notify(:member_joined, [workspace, user])
        {:ok, membership}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp do_accept(user, hash) do
    # The row is locked, so two people opening the same link cannot both win.
    invitation =
      from(i in Invitation, where: i.token_hash == ^hash, lock: "FOR UPDATE", preload: :workspace)
      |> repo().one()

    with %Invitation{} <- invitation || {:error, :not_found},
         :ok <- ensure_pending(invitation),
         :ok <- ensure_verified(user),
         :ok <- ensure_email_matches(user, invitation),
         :ok <- ensure_not_already_member(user, invitation),
         {:ok, roles} <- ensure_roles_exist(invitation) do
      membership =
        repo().insert!(%Membership{
          workspace_id: invitation.workspace_id,
          user_id: user.id,
          roles: roles
        })

      invitation |> Ecto.Changeset.change(accepted_at: now()) |> repo().update!()
      {:ok, {membership, invitation.workspace}}
    end
  end

  defp ensure_pending(invitation) do
    case Invitation.status(invitation) do
      :pending -> :ok
      other -> {:error, other}
    end
  end

  defp ensure_verified(user),
    do: if(Accounts.confirmed?(user), do: :ok, else: {:error, :unconfirmed})

  defp ensure_email_matches(user, invitation) do
    if String.downcase(user.email) == String.downcase(invitation.email),
      do: :ok,
      else: {:error, :email_mismatch}
  end

  defp ensure_not_already_member(user, invitation) do
    if repo().exists?(
         from m in Membership,
           where: m.workspace_id == ^invitation.workspace_id and m.user_id == ^user.id
       ),
       do: {:error, :already_member},
       else: :ok
  end

  # A role may have been removed (from config, or a deleted custom role) after
  # the invitation was sent. Custom roles (RP-08) count as known too.
  defp ensure_roles_exist(invitation) do
    known =
      Permissions.role_names() ++
        Map.keys(Dwarpal.Roles.permission_table(invitation.workspace_id))

    case Enum.filter(invitation.roles, &(&1 in known)) do
      [] -> {:error, :unknown_role}
      roles -> {:ok, roles}
    end
  end

  @doc """
  For someone with no account: creates one with the invited email, already
  verified (the link reached their inbox), and accepts the invitation.

  `attrs` are the registration fields (`password`, `name`, ...). Any `email` in
  them is ignored; the invited address is used. Returns `{:error, :account_exists}`
  when the address already has an account: that person should sign in and use
  `accept/2`. Other errors are those of `accept/2`, or an `Ecto.Changeset` for
  invalid fields.
  """
  @spec register_and_accept(String.t(), map()) ::
          {:ok, User.t(), Membership.t()}
          | {:error, :account_exists | Ecto.Changeset.t() | atom()}
  def register_and_accept(token, attrs) do
    with {:ok, invitation} <- get_by_token(token) |> found(),
         :ok <- ensure_pending(invitation),
         nil <- Accounts.get_user_by_email(invitation.email),
         attrs =
           attrs
           |> Map.new(fn {k, v} -> {to_string(k), v} end)
           |> Map.put("email", invitation.email),
         {:ok, user} <- register(attrs),
         {:ok, membership} <- accept(user, token) do
      {:ok, user, membership}
    else
      %User{} -> {:error, :account_exists}
      {:error, reason} -> {:error, reason}
    end
  end

  defp found({:ok, invitation}), do: {:ok, invitation}
  defp found(:error), do: {:error, :not_found}

  defp register(attrs) do
    case Accounts.register_verified_user(attrs) do
      {:ok, user} ->
        {:ok, user}

      {:error, %Ecto.Changeset{errors: errors} = changeset} ->
        # Someone registered this address a moment ago.
        if Keyword.has_key?(errors, :email),
          do: {:error, :account_exists},
          else: {:error, changeset}
    end
  end

  @doc "A changeset for the sign-up form on the invitation page."
  def change_registration(attrs \\ %{}) do
    Accounts.change_user_registration(%User{}, Map.delete(attrs, "email"), validate_unique: false)
  end

  ## Helpers

  defp normalize_email(email) when is_binary(email) do
    email = email |> String.trim() |> String.downcase()

    if Regex.match?(~r/^[^@,;\s]+@[^@,;\s]+$/, email) and byte_size(email) <= 160,
      do: {:ok, email},
      else: {:error, :invalid_email}
  end

  defp normalize_email(_), do: {:error, :invalid_email}

  defp ensure_not_member(scope, email) do
    workspace_id = scope.workspace.id

    {:ok, member?} =
      Tenant.transaction(scope, fn ->
        repo().exists?(
          from m in Membership,
            join: u in User,
            on: u.id == m.user_id,
            where: m.workspace_id == ^workspace_id and u.email == ^email
        )
      end)

    if member?, do: {:error, :already_member}, else: :ok
  end

  defp expiry do
    days = Dwarpal.Config.get([:invitations, :ttl_days])
    DateTime.utc_now(:second) |> DateTime.add(days * 86_400, :second)
  end

  defp now, do: DateTime.utc_now(:second)
end
