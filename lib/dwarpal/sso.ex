defmodule Dwarpal.Sso do
  @moduledoc """
  Enterprise SSO per workspace (ID-14): a workspace signs its people in through
  its own OIDC identity provider (Okta, Entra ID, Google Workspace, Auth0, …).

  A workspace verifies an email domain (IN-04, DNS) and configures a connection
  (`configure/2`). Once `enabled`, anyone whose email is at one of the
  workspace's **verified** domains can sign in through the provider from the
  usual sign-in page (`authorize/3`, `callback/3`). When the connection is
  `enforced`, password, magic-link and social sign-in are refused for those
  domains, so SSO is the only way in (`enforced_for?/1`).

  The connection's client secret is stored encrypted with `Dwarpal.Crypto`, so
  the feature stays off until `encryption_key` is set (the `sso.enabled`
  setting requires it).

  A session opened this way reaches the connection's workspace only. For
  someone who also belongs to another workspace it may not add or change any
  way of signing in, or use platform permissions; they sign in the normal way
  for those. An `enforced` connection is the exception: there is no other way
  in, so the session reaches everything.

  Each connection says whether its provider's two-factor is enough
  (`trust_two_factor`, on by default). When it is not, someone with two-factor
  on is asked for their code after the provider (`second_factor_required?/2`).

  Sign-in trusts the provider's email **only** when its domain is a verified
  domain of the connection's workspace, so a misconfigured provider cannot
  assert accounts it does not own. A new account is created already confirmed;
  workspace membership follows the usual verified-domain auto-join (IN-04).

  The OIDC ceremony runs through `Assent.Strategy.OIDC`; the config keys
  `[:sso, :authorize_fun]` and `[:sso, :callback_fun]` override it (a 1- or
  2-arity function, or an `{m, f, a}`) as a test seam.
  """

  import Ecto.Query

  alias Dwarpal.{Accounts, Audit, Scope, Settings, Tenant}
  alias Dwarpal.Accounts.User
  alias Dwarpal.Workspaces.{Domain, Membership, SsoConnection}

  @session_key :dwarpal_sso

  defp repo, do: Dwarpal.Config.get(:repo)

  @doc "True when SSO is switched on (needs `sso.enabled` and `encryption_key`)."
  @spec enabled?() :: boolean()
  def enabled?, do: Settings.enabled?("sso.enabled")

  ## Admin (in a workspace scope)

  @doc "The workspace's SSO connection, or `nil`. Needs `settings:edit`."
  @spec get(Scope.t()) :: SsoConnection.t() | nil
  def get(%Scope{workspace: %{id: workspace_id}} = scope) do
    Dwarpal.authorize!(scope, "settings:edit")

    {:ok, connection} =
      Tenant.transaction(scope, fn ->
        repo().get_by(SsoConnection, workspace_id: workspace_id)
      end)

    connection
  end

  @doc """
  The verified email domains of the scope's workspace, which SSO covers. Needs
  `settings:edit`.
  """
  @spec verified_domains(Scope.t()) :: [String.t()]
  def verified_domains(%Scope{workspace: %{id: workspace_id}} = scope) do
    Dwarpal.authorize!(scope, "settings:edit")

    {:ok, domains} =
      Tenant.transaction(scope, fn ->
        repo().all(
          from d in Domain,
            where: d.workspace_id == ^workspace_id and not is_nil(d.verified_at),
            order_by: d.domain,
            select: d.domain
        )
      end)

    domains
  end

  @doc """
  Creates or updates the workspace's SSO connection. Needs `settings:edit`.
  Pass `:secret` to set the client secret (it is stored encrypted); leave it out
  to keep the stored one. Returns `{:ok, connection}`, `{:error, changeset}`,
  `{:error, :forbidden}` or `{:error, :no_encryption}` when `encryption_key` is
  not configured.
  """
  @spec configure(Scope.t(), map()) ::
          {:ok, SsoConnection.t()} | {:error, Ecto.Changeset.t() | :forbidden | :no_encryption}
  def configure(%Scope{workspace: %{id: workspace_id}} = scope, attrs) do
    with :ok <- ensure_permission(scope, "settings:edit"),
         :ok <- ensure_encryption() do
      existing =
        Tenant.transaction(scope, fn ->
          repo().get_by(SsoConnection, workspace_id: workspace_id)
        end)
        |> then(fn {:ok, c} -> c end) || %SsoConnection{workspace_id: workspace_id}

      changeset =
        existing
        |> SsoConnection.changeset(attrs)
        |> put_secret(attrs)
        |> require_secret_when_enabled()

      case Tenant.transaction(scope, fn -> repo().insert_or_update(changeset) end) do
        {:ok, {:ok, connection}} ->
          Audit.log("workspace.sso_configured", workspace: scope.workspace, actor: scope.user)
          {:ok, connection}

        {:ok, {:error, changeset}} ->
          {:error, changeset}

        {:error, _} ->
          {:error, :no_encryption}
      end
    end
  end

  @doc "Removes the workspace's SSO connection. Needs `settings:edit`."
  @spec delete(Scope.t()) :: :ok | {:error, :forbidden}
  def delete(%Scope{workspace: %{id: workspace_id}} = scope) do
    with :ok <- ensure_permission(scope, "settings:edit") do
      Tenant.transaction(scope, fn ->
        repo().delete_all(from s in SsoConnection, where: s.workspace_id == ^workspace_id)
      end)

      Audit.log("workspace.sso_removed", workspace: scope.workspace, actor: scope.user)
      :ok
    end
  end

  ## Sign-in (system context, before a scope exists)

  @doc "The enabled connection for an email's verified domain, or `:none`."
  @spec for_email(String.t()) :: {:ok, SsoConnection.t()} | :none
  def for_email(email) do
    with true <- enabled?(),
         domain when is_binary(domain) <- email_domain(email),
         %SsoConnection{} = connection <- connection_for_domain(domain, enforced: false) do
      {:ok, connection}
    else
      _ -> :none
    end
  end

  @doc "True when an enabled, enforced connection covers the email's domain."
  @spec enforced_for?(String.t()) :: boolean()
  def enforced_for?(email) do
    with true <- enabled?(),
         domain when is_binary(domain) <- email_domain(email) do
      match?(%SsoConnection{}, connection_for_domain(domain, enforced: true))
    else
      _ -> false
    end
  end

  @doc """
  Starts the OIDC flow for `email`: finds the workspace's connection, builds the
  provider's authorize URL and stashes the state in the session. Returns
  `{:ok, conn, url}`, `{:error, :no_sso}` or `{:error, :provider_error}`.
  """
  @spec authorize(Plug.Conn.t(), String.t(), String.t()) ::
          {:ok, Plug.Conn.t(), String.t()} | {:error, :no_sso | :provider_error}
  def authorize(conn, email, redirect_uri) do
    with {:ok, connection} <- for_email(email),
         {:ok, %{url: url, session_params: session_params}} <-
           oidc_authorize(strategy_config(connection, redirect_uri)),
         true <- Dwarpal.Sso.HTTPAdapter.acceptable?(url) do
      state = %{"connection_id" => connection.id, "session_params" => session_params}
      {:ok, Plug.Conn.put_session(conn, @session_key, state), url}
    else
      :none -> {:error, :no_sso}
      _ -> {:error, :provider_error}
    end
  end

  @doc """
  Finishes the flow from the provider's redirect. Returns
  `{:ok, conn, user, :existing | :created}` to sign the user in, or
  `{:error, conn, reason}` (`:invalid_session`, `:provider_error`, `:no_email`,
  `:domain_mismatch` or `:invalid_user`).
  """
  @spec callback(Plug.Conn.t(), map(), String.t()) ::
          {:ok, Plug.Conn.t(), User.t(), :existing | :created}
          | {:error, Plug.Conn.t(), atom()}
  def callback(conn, params, redirect_uri) do
    saved = Plug.Conn.get_session(conn, @session_key)
    conn = Plug.Conn.delete_session(conn, @session_key)

    with %{"connection_id" => id, "session_params" => session_params} <- saved,
         %SsoConnection{} = connection <- connection_by_id(id),
         config =
           Keyword.put(strategy_config(connection, redirect_uri), :session_params, session_params),
         {:ok, %{user: claims}} <- oidc_callback(config, params),
         {:ok, email} <- claim_email(claims),
         :ok <- ensure_domain(connection, email) do
      case finish(conn, email, claims) do
        {:ok, conn, user, status} ->
          # Read when the session is created (SE-08).
          conn = Plug.Conn.put_session(conn, :dwarpal_sso_workspace, connection.workspace_id)
          {:ok, conn, user, status}

        error ->
          error
      end
    else
      nil -> {:error, conn, :invalid_session}
      %{} -> {:error, conn, :invalid_session}
      {:error, reason} when is_atom(reason) -> {:error, conn, reason}
      _ -> {:error, conn, :provider_error}
    end
  end

  @doc """
  True when the sign-in `callback/3` just accepted still owes Dwarpal's second
  factor: the connection does not trust the provider's, and the person has one.
  Send them through `Dwarpal.Auth.start_two_factor/3` instead of signing in.
  """
  @spec second_factor_required?(Plug.Conn.t(), User.t()) :: boolean()
  def second_factor_required?(conn, %User{} = user) do
    case Plug.Conn.get_session(conn, :dwarpal_sso_workspace) do
      nil ->
        false

      workspace_id ->
        not trusts_two_factor?(workspace_id) and Dwarpal.Auth.two_factor_required?(conn, user)
    end
  end

  @doc false
  def trusts_two_factor?(workspace_id) do
    not Tenant.system(fn ->
      repo().exists?(
        from s in SsoConnection,
          where: s.workspace_id == ^workspace_id and s.trust_two_factor == false
      )
    end)
  end

  @doc false
  # What a session made by SSO may do, worked out each time it is read so that
  # joining another workspace or changing the connection applies at once.
  def restrict_session(%User{sso_workspace_id: nil} = user), do: user

  def restrict_session(%User{sso_workspace_id: workspace_id} = user) do
    if enforced_for?(user.email) do
      user
    else
      lock = if member_elsewhere?(user, workspace_id), do: :sso
      %{user | sso_limited_to: workspace_id, credential_lock: lock}
    end
  end

  defp member_elsewhere?(%User{id: user_id}, workspace_id) do
    Tenant.system(fn ->
      repo().exists?(
        from m in Membership,
          join: w in assoc(m, :workspace),
          where: m.user_id == ^user_id and w.id != ^workspace_id and is_nil(w.deleted_at)
      )
    end)
  end

  ## Internals

  defp finish(conn, email, claims) do
    case Accounts.get_user_by_email(email) do
      %User{} = user ->
        {:ok, conn, user, :existing}

      nil ->
        changeset =
          User.provider_registration_changeset(
            %User{},
            %{email: email, name: claims["name"]},
            email_verified: true
          )

        case repo().insert(changeset) do
          {:ok, user} ->
            Dwarpal.Workspaces.after_user_verified(user)
            {:ok, conn, user, :created}

          {:error, _changeset} ->
            {:error, conn, :invalid_user}
        end
    end
  end

  defp ensure_permission(scope, permission) do
    if Dwarpal.can?(scope, permission), do: :ok, else: {:error, :forbidden}
  end

  defp ensure_encryption do
    if Dwarpal.Crypto.configured?(), do: :ok, else: {:error, :no_encryption}
  end

  # An enabled connection must have a secret to sign in with (new or stored).
  defp require_secret_when_enabled(changeset) do
    if Ecto.Changeset.get_field(changeset, :enabled) and
         Ecto.Changeset.get_field(changeset, :client_secret) in [nil, ""] do
      Ecto.Changeset.add_error(changeset, :client_secret, "is required to enable SSO")
    else
      changeset
    end
  end

  defp put_secret(changeset, attrs) do
    case attrs[:secret] || attrs["secret"] do
      secret when is_binary(secret) and secret != "" ->
        Ecto.Changeset.put_change(changeset, :client_secret, Dwarpal.Crypto.encrypt(secret))

      _ ->
        changeset
    end
  end

  defp connection_for_domain(domain, enforced: enforced?) do
    Tenant.system(fn ->
      query =
        from s in SsoConnection,
          join: d in Domain,
          on: d.workspace_id == s.workspace_id,
          where:
            d.domain == ^domain and not is_nil(d.verified_at) and
              s.enabled == true,
          limit: 1,
          select: s

      query = if enforced?, do: where(query, [s], s.enforced == true), else: query
      repo().one(query)
    end)
  end

  defp connection_by_id(id) do
    Tenant.system(fn -> repo().get(SsoConnection, id) end)
  end

  defp ensure_domain(%SsoConnection{workspace_id: workspace_id}, email) do
    domain = email_domain(email)

    verified? =
      Tenant.system(fn ->
        repo().exists?(
          from d in Domain,
            where:
              d.workspace_id == ^workspace_id and d.domain == ^domain and
                not is_nil(d.verified_at)
        )
      end)

    if verified?, do: :ok, else: {:error, :domain_mismatch}
  end

  defp claim_email(claims) do
    case claims["email"] do
      email when is_binary(email) and email != "" -> {:ok, String.downcase(String.trim(email))}
      _ -> {:error, :no_email}
    end
  end

  defp email_domain(email) when is_binary(email) do
    case email |> String.trim() |> String.downcase() |> String.split("@") do
      [_user, domain] when domain != "" -> domain
      _ -> nil
    end
  end

  defp email_domain(_), do: nil

  defp strategy_config(%SsoConnection{} = connection, redirect_uri) do
    [
      client_id: connection.client_id,
      client_secret: SsoConnection.client_secret(connection),
      base_url: connection.discovery_url,
      redirect_uri: redirect_uri,
      http_adapter: Dwarpal.Sso.HTTPAdapter
    ]
  end

  defp oidc_authorize(config) do
    case Dwarpal.Config.get([:sso, :authorize_fun]) do
      fun when is_function(fun, 1) -> fun.(config)
      {m, f, a} -> apply(m, f, [config | a])
      _ -> Assent.Strategy.OIDC.authorize_url(config)
    end
  end

  defp oidc_callback(config, params) do
    case Dwarpal.Config.get([:sso, :callback_fun]) do
      fun when is_function(fun, 2) -> fun.(config, params)
      {m, f, a} -> apply(m, f, [config, params | a])
      _ -> Assent.Strategy.OIDC.callback(config, params)
    end
  end
end
