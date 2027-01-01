defmodule Dwarpal.Workspaces.CustomDomains do
  @moduledoc """
  Custom routing domains per workspace (WS-06). A workspace claims a hostname,
  proves control with a DNS TXT record, and requests arriving on that host then
  resolve to the workspace (see `Dwarpal.Workspaces.Resolver.CustomDomain`).

      {:ok, d} = Dwarpal.Workspaces.CustomDomains.claim(scope, "app.acme.com")
      # Add a DNS TXT record on app.acme.com: dwarpal-verify=<d.verification_token>
      {:ok, d} = Dwarpal.Workspaces.CustomDomains.verify(scope, d.id)

  A host routes nothing until it is **verified**, and a verified host belongs to
  exactly one workspace (several may claim it, first to prove control wins). The
  whole feature is off until `custom_domains.enabled`. Managing hosts needs
  `members:manage`.

  This is **not** `Dwarpal.Workspaces.Domains` (IN-04): that matches *email*
  domains to auto-admit users; this maps *HTTP hosts* to workspaces for routing.
  Resolving a host only ever yields a slug — membership is still checked when the
  scope loads, so a custom host can never grant access it shouldn't.
  """

  import Ecto.Query

  alias Dwarpal.{Audit, Members, Query, Scope, Tenant}
  alias Dwarpal.Workspaces.{CustomDomain, Domains, Workspace}

  defp repo, do: Dwarpal.Config.get(:repo)

  @type error ::
          :forbidden
          | :disabled
          | :invalid_host
          | :taken
          | :not_found
          | :dns_unverified

  @doc "True when custom domains are switched on (`custom_domains.enabled`)."
  @spec enabled?() :: boolean()
  def enabled?, do: Dwarpal.Settings.get("custom_domains.enabled") == true

  ## Managing hosts (needs `members:manage`)

  @doc """
  Claims `host` for the scope's workspace and returns it with a
  `verification_token`. Idempotent: re-claiming a host the workspace already has
  returns the existing row. Refuses a host another workspace has verified
  (`:taken`) or a malformed hostname (`:invalid_host`).
  """
  @spec claim(Scope.t(), String.t()) :: {:ok, CustomDomain.t()} | {:error, error()}
  def claim(%Scope{} = scope, host) do
    with :ok <- ensure_enabled(),
         {:ok, host} <- normalize(host),
         :ok <- Members.check_permission(scope, "members:manage"),
         :ok <- ensure_not_taken_elsewhere(scope, host) do
      workspace_id = Query.workspace_id!(scope)

      {:ok, record} =
        Tenant.transaction(scope, fn ->
          case repo().get_by(CustomDomain, workspace_id: workspace_id, host: host) do
            %CustomDomain{} = existing ->
              existing

            nil ->
              repo().insert!(%CustomDomain{
                workspace_id: workspace_id,
                host: host,
                verification_token: gen_token()
              })
          end
        end)

      Audit.log("custom_domain.claimed",
        workspace: workspace_id,
        actor: scope.user,
        metadata: %{host: host}
      )

      {:ok, record}
    end
  end

  @doc """
  Checks the host's DNS TXT records for `dwarpal-verify=<token>` and, if found,
  marks it verified. Returns `{:error, :dns_unverified}` when the record is
  missing, or `{:error, :taken}` if another workspace verified it first.
  """
  @spec verify(Scope.t(), Ecto.UUID.t()) :: {:ok, CustomDomain.t()} | {:error, error()}
  def verify(%Scope{} = scope, id) do
    with :ok <- ensure_enabled(),
         :ok <- Members.check_permission(scope, "members:manage"),
         {:ok, domain} <- fetch(scope, id) do
      cond do
        CustomDomain.verified?(domain) ->
          {:ok, domain}

        not txt_verified?(domain) ->
          {:error, :dns_unverified}

        true ->
          with :ok <- ensure_not_taken_elsewhere(scope, domain.host) do
            # The partial unique index is the backstop for a race the pre-check
            # misses; a violation aborts the transaction (`{:error, :rollback}`),
            # which also means the host was taken.
            result =
              Tenant.transaction(scope, fn ->
                domain
                |> Ecto.Changeset.change(verified_at: now())
                |> Ecto.Changeset.unique_constraint(:host,
                  name: :dwarpal_verified_custom_domain_index
                )
                |> repo().update()
              end)

            case result do
              {:ok, {:ok, verified}} ->
                Audit.log("custom_domain.verified",
                  workspace: domain.workspace_id,
                  actor: scope.user,
                  metadata: %{host: domain.host}
                )

                {:ok, verified}

              _ ->
                {:error, :taken}
            end
          end
      end
    end
  end

  @doc "Removes a claimed host. Stops routing on it; nothing else changes."
  @spec remove(Scope.t(), Ecto.UUID.t()) :: :ok | {:error, error()}
  def remove(%Scope{} = scope, id) do
    with :ok <- Members.check_permission(scope, "members:manage"),
         {:ok, domain} <- fetch(scope, id) do
      {:ok, _} = Tenant.transaction(scope, fn -> repo().delete!(domain) end)

      Audit.log("custom_domain.removed",
        workspace: domain.workspace_id,
        actor: scope.user,
        metadata: %{host: domain.host}
      )

      :ok
    end
  end

  @doc "The scope's workspace's claimed hosts, newest first. Needs `members:manage`."
  @spec list(Scope.t()) :: {:ok, [CustomDomain.t()]} | {:error, :forbidden}
  def list(%Scope{} = scope) do
    with :ok <- Members.check_permission(scope, "members:manage") do
      {:ok, domains} =
        Tenant.transaction(scope, fn ->
          repo().all(
            from(c in Query.scoped(CustomDomain, scope), order_by: [desc: c.inserted_at])
          )
        end)

      {:ok, domains}
    end
  end

  @doc "The DNS TXT record value to publish for `domain` to prove control."
  @spec verification_record(CustomDomain.t()) :: String.t()
  def verification_record(%CustomDomain{verification_token: token}),
    do: "dwarpal-verify=" <> token

  ## Resolution (called with no scope, before a workspace is loaded)

  @doc """
  The slug of the workspace a verified `host` routes to, or `:none`. Reads in the
  system context, since resolution runs before any workspace scope exists.
  Yields `:none` when the feature is off, so turning it off stops routing.
  """
  @spec resolve_host(String.t() | nil) :: {:ok, String.t()} | :none
  def resolve_host(host) when is_binary(host) do
    with true <- enabled?(),
         {:ok, normalized} <- normalize(host) do
      slug =
        Tenant.system(fn ->
          repo().one(
            from c in CustomDomain,
              join: w in Workspace,
              on: w.id == c.workspace_id,
              where: c.host == ^normalized and not is_nil(c.verified_at) and is_nil(w.deleted_at),
              select: w.slug
          )
        end)

      if is_binary(slug), do: {:ok, slug}, else: :none
    else
      _ -> :none
    end
  end

  def resolve_host(_), do: :none

  @doc """
  The domain links to the workspace should use: the first verified one that has
  served a request (`mark_live/1`), or `nil` when there is none or the feature is
  off.
  """
  @spec primary_host(Workspace.t() | String.t()) :: String.t() | nil
  def primary_host(%{slug: slug}), do: primary_host(slug)

  def primary_host(slug) when is_binary(slug) do
    if enabled?() do
      Tenant.system(fn ->
        repo().one(
          from c in CustomDomain,
            join: w in Workspace,
            on: w.id == c.workspace_id,
            where:
              w.slug == ^slug and not is_nil(c.verified_at) and not is_nil(c.live_at) and
                is_nil(w.deleted_at),
            order_by: [asc: c.verified_at, asc: c.host],
            limit: 1,
            select: c.host
        )
      end)
    end
  end

  @doc """
  Records that a verified `host` serves the app, so links may use it. Call it for
  a request that arrived on the host over the scheme links are written with: such
  a request shows that DNS, the proxy and the certificate are in place.

  A no-op for a host that is not verified or is already live.
  """
  @spec mark_live(String.t()) :: :ok
  def mark_live(host) when is_binary(host) do
    with true <- enabled?(),
         false <- own_host?(host),
         {:ok, host} <- normalize(host) do
      Tenant.system(fn ->
        repo().update_all(
          from(c in CustomDomain,
            where: c.host == ^host and not is_nil(c.verified_at) and is_nil(c.live_at)
          ),
          set: [live_at: now()]
        )
      end)
    end

    :ok
  end

  # Whether `host` is the app's base domain or under it, and so never a
  # workspace's own domain.
  @doc false
  def own_host?(host) when is_binary(host) do
    case Dwarpal.Config.get([:workspace, :subdomain, :base]) do
      base when base in [nil, ""] ->
        false

      base ->
        host = String.downcase(host)
        base = String.downcase(base)
        host == base or String.ends_with?(host, "." <> base)
    end
  end

  @doc """
  Whether a LiveView connection may come from `uri`: the base domain, anything
  under it, or a verified custom domain. For the endpoint, in place of a list
  that cannot name the domains workspaces add while the app runs:

      config :my_app, MyAppWeb.Endpoint,
        check_origin: {Dwarpal.Workspaces.CustomDomains, :allowed_origin?, []}
  """
  @spec allowed_origin?(URI.t()) :: boolean()
  def allowed_origin?(%URI{host: host}) when is_binary(host),
    do: own_host?(host) or match?({:ok, _}, resolve_host(host))

  def allowed_origin?(_uri), do: false

  ## Internals

  defp ensure_enabled, do: if(enabled?(), do: :ok, else: {:error, :disabled})

  defp ensure_not_taken_elsewhere(scope, host) do
    workspace_id = Query.workspace_id!(scope)

    taken? =
      Tenant.system(fn ->
        repo().exists?(
          from c in CustomDomain,
            where:
              c.host == ^host and not is_nil(c.verified_at) and
                c.workspace_id != ^workspace_id
        )
      end)

    if taken?, do: {:error, :taken}, else: :ok
  end

  defp fetch(scope, id) do
    # Filtered here too: row security does not apply to every database role.
    {:ok, domain} =
      Tenant.transaction(scope, fn -> repo().get(Query.scoped(CustomDomain, scope), id) end)

    if domain, do: {:ok, domain}, else: {:error, :not_found}
  end

  defp normalize(host) when is_binary(host) do
    normalized = host |> String.trim() |> String.downcase() |> String.trim_trailing(".")

    if Regex.match?(~r/\A(?=.{1,253}\z)([a-z0-9](-?[a-z0-9])*\.)+[a-z]{2,}\z/, normalized),
      do: {:ok, normalized},
      else: {:error, :invalid_host}
  end

  defp normalize(_), do: {:error, :invalid_host}

  defp txt_verified?(%CustomDomain{host: host, verification_token: token}) do
    ("dwarpal-verify=" <> token) in txt_records(host)
  end

  defp txt_records(host) do
    case Dwarpal.Config.get([:custom_domains, :dns]) do
      fun when is_function(fun, 1) -> fun.(host)
      {m, f, a} -> apply(m, f, [host | a])
      _ -> Domains.resolve_txt(host)
    end
  end

  defp gen_token, do: :crypto.strong_rand_bytes(16) |> Base.url_encode64(padding: false)

  defp now, do: DateTime.utc_now(:second)
end
