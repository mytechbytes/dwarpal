defmodule Dwarpal.Workspaces.Domains do
  @moduledoc """
  Join a workspace by verified email domain (IN-04). A workspace claims a
  domain, proves control with a DNS TXT record, and may then auto-admit any
  account whose **verified** primary email is at that domain.

  Turning "I control an email at this domain" into "I am a member" is only safe
  if the workspace genuinely owns the domain, so a claimed domain admits no one
  until it is **verified**:

      {:ok, d} = Dwarpal.Workspaces.Domains.claim_domain(scope, "example.com")
      # Add a DNS TXT record on example.com: dwarpal-verify=<d.verification_token>
      {:ok, d} = Dwarpal.Workspaces.Domains.verify_domain(scope, d.id)
      {:ok, d} = Dwarpal.Workspaces.Domains.set_policy(scope, d.id, auto_join: true, join_role: "member")

  After that, `join_by_domain/1` (called at sign-in) adds a matching account as a
  member. A verified domain belongs to exactly one workspace, public email
  providers cannot be claimed (`domains.blocklist`), and the whole feature is off
  until `domains.enabled`. A domain joiner can never be made an owner.

  Disabling or removing a domain stops new joins only; members already added
  stay, as switching an app off keeps its data.
  """

  import Ecto.Query

  alias Dwarpal.{Accounts, Audit, Callbacks, Members, Plans, Query, Scope, Tenant}
  alias Dwarpal.Invitations.Invitation
  alias Dwarpal.Workspaces.{Domain, Membership, Workspace}

  @owner_role "owner"

  defp repo, do: Dwarpal.Config.get(:repo)

  @type error ::
          :forbidden
          | :disabled
          | :invalid_domain
          | :blocked_domain
          | :taken
          | :not_found
          | :dns_unverified
          | :unknown_role
          | :owner_role

  @doc "True when join-by-domain is switched on (`domains.enabled`)."
  @spec enabled?() :: boolean()
  def enabled?, do: Dwarpal.Settings.get("domains.enabled") == true

  ## Managing domains (needs `members:manage`)

  @doc """
  Claims `domain` for the scope's workspace and returns it with a
  `verification_token`. Idempotent: re-claiming a domain the workspace already
  has returns the existing row. Refuses a blocked public provider
  (`:blocked_domain`) or a domain another workspace has verified (`:taken`).
  """
  @spec claim_domain(Scope.t(), String.t()) :: {:ok, Domain.t()} | {:error, error()}
  def claim_domain(%Scope{} = scope, domain) do
    with :ok <- ensure_enabled(),
         {:ok, domain} <- normalize(domain),
         :ok <- ensure_not_blocked(domain),
         :ok <- Members.check_permission(scope, "members:manage"),
         :ok <- ensure_not_taken_elsewhere(scope, domain) do
      workspace_id = Query.workspace_id!(scope)

      {:ok, record} =
        Tenant.transaction(scope, fn ->
          case repo().get_by(Domain, workspace_id: workspace_id, domain: domain) do
            %Domain{} = existing ->
              existing

            nil ->
              repo().insert!(%Domain{
                workspace_id: workspace_id,
                domain: domain,
                verification_token: gen_token()
              })
          end
        end)

      Audit.log("domain.claimed",
        workspace: workspace_id,
        actor: scope.user,
        metadata: %{domain: domain}
      )

      {:ok, record}
    end
  end

  @doc """
  Checks the domain's DNS TXT records for `dwarpal-verify=<token>` and, if found,
  marks it verified. Returns `{:error, :dns_unverified}` when the record is
  missing, or `{:error, :taken}` if another workspace verified it first.
  """
  @spec verify_domain(Scope.t(), Ecto.UUID.t()) :: {:ok, Domain.t()} | {:error, error()}
  def verify_domain(%Scope{} = scope, id) do
    with :ok <- ensure_enabled(),
         :ok <- Members.check_permission(scope, "members:manage"),
         {:ok, domain} <- fetch_domain(scope, id) do
      cond do
        Domain.verified?(domain) ->
          {:ok, domain}

        not txt_verified?(domain) ->
          {:error, :dns_unverified}

        true ->
          {:ok, result} =
            Tenant.transaction(scope, fn ->
              domain
              |> Ecto.Changeset.change(verified_at: now())
              |> Ecto.Changeset.unique_constraint(:domain, name: :dwarpal_verified_domain_index)
              |> repo().update()
            end)

          case result do
            {:ok, verified} ->
              Audit.log("domain.verified",
                workspace: domain.workspace_id,
                actor: scope.user,
                metadata: %{domain: domain.domain}
              )

              {:ok, verified}

            {:error, _changeset} ->
              {:error, :taken}
          end
      end
    end
  end

  @doc """
  Sets a domain's join policy. Options (all optional, merged onto the current
  row): `:auto_join`, `:join_role` and `:include_subdomains`. The role must be
  one the actor can grant, and never `owner`.
  """
  @spec set_policy(Scope.t(), Ecto.UUID.t(), keyword()) :: {:ok, Domain.t()} | {:error, error()}
  def set_policy(%Scope{} = scope, id, opts) do
    with :ok <- ensure_enabled(),
         {:ok, domain} <- fetch_domain(scope, id) do
      attrs = %{
        auto_join: Keyword.get(opts, :auto_join, domain.auto_join),
        join_role: to_string(Keyword.get(opts, :join_role, domain.join_role)),
        include_subdomains: Keyword.get(opts, :include_subdomains, domain.include_subdomains)
      }

      with :ok <- ensure_grantable_role(scope, attrs.join_role) do
        {:ok, updated} =
          Tenant.transaction(scope, fn ->
            domain |> Domain.policy_changeset(attrs) |> repo().update!()
          end)

        {:ok, updated}
      end
    end
  end

  @doc "Removes a claimed domain. Members already added by it stay."
  @spec remove_domain(Scope.t(), Ecto.UUID.t()) :: :ok | {:error, error()}
  def remove_domain(%Scope{} = scope, id) do
    with :ok <- Members.check_permission(scope, "members:manage"),
         {:ok, domain} <- fetch_domain(scope, id) do
      {:ok, _} = Tenant.transaction(scope, fn -> repo().delete!(domain) end)

      Audit.log("domain.removed",
        workspace: domain.workspace_id,
        actor: scope.user,
        metadata: %{domain: domain.domain}
      )

      :ok
    end
  end

  @doc "The scope's workspace's claimed domains, newest first. Needs `members:manage`."
  @spec list(Scope.t()) :: {:ok, [Domain.t()]} | {:error, :forbidden}
  def list(%Scope{} = scope) do
    with :ok <- Members.check_permission(scope, "members:manage") do
      {:ok, domains} =
        Tenant.transaction(scope, fn ->
          repo().all(from d in Query.scoped(Domain, scope), order_by: [desc: d.inserted_at])
        end)

      {:ok, domains}
    end
  end

  ## Joining (called at sign-in)

  @doc """
  Adds `user` to every workspace that has a verified, auto-join domain matching
  their verified primary email and that they are not already in. Skips a
  workspace where they have an open invitation (its roles are more specific), a
  suspended or soft-deleted workspace, and one already at its seat limit.
  Returns the memberships created (often none). Safe to call on every sign-in.
  """
  @spec join_by_domain(Accounts.User.t()) :: [Membership.t()]
  def join_by_domain(user) do
    if Dwarpal.Tenancy.workspaces?(Dwarpal.Tenancy.current()) and enabled?() and
         Accounts.confirmed?(user) do
      email = String.downcase(user.email)
      domain = email_domain(email)

      Tenant.system(fn -> candidate_domains(domain) end)
      |> Enum.flat_map(fn record ->
        case join_one(user, email, record) do
          {:ok, membership} -> [membership]
          _ -> []
        end
      end)
    else
      []
    end
  end

  # Every check runs before the insert, inside one system transaction, so the
  # seat count cannot go stale. A refusal returns without rolling back: under
  # row-level security this transaction is nested in the system one.
  defp join_one(user, email, record) do
    result =
      Tenant.system(fn ->
        repo().transaction(fn ->
          workspace = repo().get(Workspace, record.workspace_id)

          with {:ok, roles} <- Members.validate_roles(record.workspace_id, [record.join_role]),
               true <- not is_nil(workspace) and Workspace.active?(workspace),
               false <- already_member?(record.workspace_id, user.id),
               false <- open_invitation?(record.workspace_id, email),
               :ok <- Plans.check_seat(record.workspace_id, email) do
            membership =
              repo().insert!(%Membership{
                workspace_id: record.workspace_id,
                user_id: user.id,
                roles: roles
              })

            {membership, workspace}
          else
            _ -> :skip
          end
        end)
      end)

    case result do
      {:ok, {membership, workspace}} ->
        Audit.log("member.joined",
          workspace: workspace,
          actor: user,
          metadata: %{via: "domain", domain: record.domain}
        )

        Callbacks.notify(:member_joined, [workspace, user])
        {:ok, membership}

      {:ok, :skip} ->
        :skip
    end
  end

  defp candidate_domains(email_domain) do
    repo().all(from d in Domain, where: not is_nil(d.verified_at) and d.auto_join == true)
    |> Enum.filter(&domain_matches?(&1, email_domain))
  end

  defp domain_matches?(%Domain{domain: d, include_subdomains: subs?}, email_domain) do
    email_domain == d or (subs? and String.ends_with?(email_domain, "." <> d))
  end

  defp already_member?(workspace_id, user_id) do
    repo().exists?(
      from m in Membership, where: m.workspace_id == ^workspace_id and m.user_id == ^user_id
    )
  end

  defp open_invitation?(workspace_id, email) do
    now = DateTime.utc_now()

    repo().exists?(
      from i in Invitation,
        where:
          i.workspace_id == ^workspace_id and i.email == ^email and is_nil(i.accepted_at) and
            is_nil(i.revoked_at) and i.expires_at > ^now
    )
  end

  ## Helpers

  defp ensure_enabled, do: if(enabled?(), do: :ok, else: {:error, :disabled})

  defp ensure_not_blocked(domain) do
    blocklist = Dwarpal.Config.get([:domains, :blocklist]) || []
    if domain in blocklist, do: {:error, :blocked_domain}, else: :ok
  end

  defp ensure_not_taken_elsewhere(scope, domain) do
    workspace_id = Query.workspace_id!(scope)

    taken? =
      Tenant.system(fn ->
        repo().exists?(
          from d in Domain,
            where:
              d.domain == ^domain and not is_nil(d.verified_at) and
                d.workspace_id != ^workspace_id
        )
      end)

    if taken?, do: {:error, :taken}, else: :ok
  end

  defp ensure_grantable_role(_scope, @owner_role), do: {:error, :owner_role}

  defp ensure_grantable_role(scope, role) do
    case Members.validate_roles(scope, [role]) do
      {:ok, _} -> Members.check_grant(scope, [role])
      {:error, _} -> {:error, :unknown_role}
    end
  end

  @grace_days 7

  @doc """
  Looks up every verified domain's DNS record again. A domain whose record has
  been missing for #{@grace_days} days stops being verified, so it admits no
  one until it is verified again. The daily maintenance runs this. Returns how
  many were unverified.
  """
  @spec recheck_verified() :: non_neg_integer()
  def recheck_verified do
    Tenant.system(fn -> repo().all(from d in Domain, where: not is_nil(d.verified_at)) end)
    |> Enum.count(&(recheck(&1) == :unverified))
  end

  defp recheck(domain) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    cond do
      txt_verified?(domain) ->
        if domain.failing_since, do: change_domain(domain, failing_since: nil)
        :ok

      is_nil(domain.failing_since) ->
        change_domain(domain, failing_since: now)
        :failing

      DateTime.diff(now, domain.failing_since, :day) < @grace_days ->
        :failing

      true ->
        change_domain(domain, verified_at: nil, failing_since: nil)

        Audit.log("domain.unverified",
          workspace: domain.workspace_id,
          metadata: %{domain: domain.domain}
        )

        :unverified
    end
  end

  defp change_domain(domain, changes) do
    Tenant.system(fn -> repo().update!(Ecto.Changeset.change(domain, changes)) end)
  end

  defp fetch_domain(scope, id) do
    # Filtered here too: row security does not apply to every database role.
    {:ok, domain} =
      Tenant.transaction(scope, fn -> repo().get(Query.scoped(Domain, scope), id) end)

    if domain, do: {:ok, domain}, else: {:error, :not_found}
  end

  defp normalize(domain) when is_binary(domain) do
    normalized =
      domain |> String.trim() |> String.downcase() |> String.trim_leading("@")

    if Regex.match?(~r/\A(?=.{1,253}\z)([a-z0-9](-?[a-z0-9])*\.)+[a-z]{2,}\z/, normalized),
      do: {:ok, normalized},
      else: {:error, :invalid_domain}
  end

  defp normalize(_), do: {:error, :invalid_domain}

  defp email_domain(email), do: email |> String.split("@") |> List.last() |> String.downcase()

  defp txt_verified?(%Domain{domain: domain, verification_token: token}) do
    ("dwarpal-verify=" <> token) in txt_records(domain)
  end

  defp txt_records(domain) do
    case Dwarpal.Config.get([:domains, :dns]) do
      fun when is_function(fun, 1) -> fun.(domain)
      {m, f, a} -> apply(m, f, [domain | a])
      _ -> resolve_txt(domain)
    end
  end

  @doc false
  # A live DNS TXT lookup, joining each record's chunks. Override with
  # `config :dwarpal, domains: [dns: fun_or_mfa]`, e.g. in tests.
  def resolve_txt(domain) do
    domain
    |> to_charlist()
    |> :inet_res.lookup(:in, :txt)
    |> Enum.map(fn chunks -> chunks |> Enum.map(&to_string/1) |> Enum.join() end)
  rescue
    _ -> []
  end

  defp gen_token, do: :crypto.strong_rand_bytes(16) |> Base.url_encode64(padding: false)

  defp now, do: DateTime.utc_now(:second)
end
