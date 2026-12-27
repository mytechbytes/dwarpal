defmodule Dwarpal.Auth do
  @moduledoc """
  Plugs and helpers for signing in with the browser session (cookie transport).

  Import it in the host app's router and controllers:

      import Dwarpal.Auth

      pipeline :browser do
        # ...
        plug :fetch_current_scope_for_user
      end

      scope "/", MyAppWeb do
        pipe_through [:browser, :require_authenticated_user]
      end

  The session token lives in the Phoenix session, and optionally in a signed
  "remember me" cookie. Only a hash of it is stored in the database, so a
  session can be revoked from the server.

  Signing in and out rotate the session id (SE-03), so a session id set before
  sign-in cannot be reused afterwards.
  """

  import Plug.Conn
  import Phoenix.Controller

  alias Dwarpal.{Accounts, Scope}
  alias Dwarpal.Accounts.UserToken

  @doc """
  Signs the user in: creates a session token, rotates the session and redirects.

  `params` may hold `"remember_me" => "true"`. The user is sent back to the
  page they were trying to reach, or to `auth.signed_in_path`.
  """
  def log_in_user(conn, user, params \\ %{}) do
    return_to = get_session(conn, :user_return_to)

    conn
    |> create_session(user, remember_me?(params))
    |> redirect(to: safe_path(return_to) || Dwarpal.Config.get([:auth, :signed_in_path]))
  end

  @pending_two_factor_key :pending_two_factor
  @pending_two_factor_ttl_seconds 600

  @doc """
  True when `user` must pass a second factor before being signed in (ID-12):
  two-factor is offered (the `two_factor.enabled` setting, which needs
  `encryption_key`) and this account has it active. A sign-in flow checks this
  after the password (or other first factor) and, when true, calls
  `start_two_factor/3` and sends the user to the challenge page instead of
  `log_in_user/3`.
  """
  @spec two_factor_required?(Accounts.User.t()) :: boolean()
  def two_factor_required?(%Accounts.User{} = user) do
    Dwarpal.Settings.enabled?("two_factor.enabled") and Dwarpal.TwoFactor.enabled_for?(user)
  end

  @trusted_device_cookie "_dwarpal_2fa_trusted"

  @doc """
  True when `user` must pass a second factor on this connection: two-factor is on
  for the account and this browser is not a remembered device. Sign-in flows
  call this two-argument form; the one-argument form ignores the
  trusted-device cookie.
  """
  @spec two_factor_required?(Plug.Conn.t(), Accounts.User.t()) :: boolean()
  def two_factor_required?(%Plug.Conn{} = conn, %Accounts.User{} = user),
    do: two_factor_required?(user) and not device_trusted?(conn, user)

  @doc "True when a \"remember this device\" choice is offered (`two_factor.remember_device_days` > 0)."
  @spec remember_device_offered?() :: boolean()
  def remember_device_offered?, do: remember_device_days() > 0

  @doc """
  Remembers this browser for `user`, in a signed cookie, so later sign-ins skip
  the second factor until it expires (`two_factor.remember_device_days`). Call it
  after the code checks out when the user asked to be remembered. The cookie only
  skips the second factor; the first factor is still required, so a stolen cookie
  is not enough to sign in.
  """
  @spec trust_device(Plug.Conn.t(), Accounts.User.t()) :: Plug.Conn.t()
  def trust_device(conn, %Accounts.User{id: id}) do
    put_resp_cookie(conn, @trusted_device_cookie, id,
      sign: true,
      max_age: remember_device_days() * 24 * 60 * 60,
      same_site: "Lax",
      http_only: true,
      secure: Dwarpal.Config.get([:auth, :secure_cookies])
    )
  end

  @doc "True when this browser holds a valid, unexpired trusted-device cookie for `user`."
  @spec device_trusted?(Plug.Conn.t(), Accounts.User.t()) :: boolean()
  def device_trusted?(conn, %Accounts.User{id: id}) do
    if remember_device_offered?() do
      conn = fetch_cookies(conn, signed: [@trusted_device_cookie])
      conn.cookies[@trusted_device_cookie] == id
    else
      false
    end
  end

  @doc """
  Records, in the session, that `user` has passed the first factor and now owes a
  second one. Keeps their remember-me choice. No session token is created yet, so
  the user is not signed in; redirect to your challenge page.
  """
  @spec start_two_factor(Plug.Conn.t(), Accounts.User.t(), map()) :: Plug.Conn.t()
  def start_two_factor(conn, %Accounts.User{} = user, params \\ %{}) do
    put_session(conn, @pending_two_factor_key, %{
      "user_id" => user.id,
      "remember_me" => remember_me?(params),
      "at" => System.system_time(:second)
    })
  end

  @doc """
  The user part-way through two-factor sign-in on this connection, or `nil` when
  there is none or the challenge has expired. Use it to guard the challenge page
  and to look up whose code to check with `Dwarpal.TwoFactor.verify/2`.
  """
  @spec pending_two_factor_user(Plug.Conn.t()) :: Accounts.User.t() | nil
  def pending_two_factor_user(conn) do
    with %{"user_id" => id, "at" => at} <- get_session(conn, @pending_two_factor_key),
         true <- System.system_time(:second) - at <= @pending_two_factor_ttl_seconds,
         %Accounts.User{} = user <- Accounts.get_user(id),
         # Too many wrong codes: sign in again from the start.
         false <- Dwarpal.TwoFactor.locked?(user) do
      user
    else
      _ -> nil
    end
  end

  @doc """
  Finishes sign-in once the second factor has been verified: clears the pending
  marker, creates the session with the remembered choice, and redirects. Verify
  the code with `Dwarpal.TwoFactor.verify/2` first; this does not re-check it.
  """
  @spec complete_two_factor(Plug.Conn.t()) :: Plug.Conn.t()
  def complete_two_factor(conn) do
    pending = get_session(conn, @pending_two_factor_key) || %{}
    return_to = get_session(conn, :user_return_to)
    conn = delete_session(conn, @pending_two_factor_key)

    case Accounts.get_user(pending["user_id"]) do
      %Accounts.User{} = user ->
        conn
        |> create_session(user, pending["remember_me"] == true)
        |> redirect(to: safe_path(return_to) || Dwarpal.Config.get([:auth, :signed_in_path]))

      _ ->
        redirect(conn, to: Dwarpal.Config.get([:auth, :sign_in_path]))
    end
  end

  @doc """
  Signs the user in without redirecting. The session is rotated and any
  session of a previous user on this connection is ended.
  """
  def create_session(conn, user, remember_me? \\ false) do
    pending = get_session(conn, Dwarpal.OAuth.pending_session_key())
    delete_current_session_token(conn)

    token =
      Accounts.generate_user_session_token(user,
        remember_me: remember_me?,
        sso_workspace_id: get_session(conn, :dwarpal_sso_workspace),
        user_agent: conn |> get_req_header("user-agent") |> List.first(),
        ip: client_ip(conn)
      )

    # A provider sign-in that matched this account is linked now that the
    # user has proved they own it. A mismatch or expiry just leaves it unlinked.
    if pending, do: Dwarpal.Identities.link_pending(user, pending)

    ip = client_ip(conn)
    Dwarpal.Audit.log("user.signed_in", actor: user, ip: ip)
    Dwarpal.Telemetry.count([:sign_in, :success], %{user_id: user.id, ip: ip})

    # Join any workspace whose verified domain matches this account (IN-04). A
    # failure here must never block a sign-in, so it is contained.
    join_by_domain(user)

    conn
    |> renew_session()
    |> put_token_in_session(token)
    |> maybe_write_remember_me_cookie(token, remember_me?)
  end

  @doc """
  The client's IP address as a string, for rate limits and the audit log. It is
  the connection's `remote_ip`; behind a proxy, set that first with a plug such
  as `RemoteIp`. In a LiveView, pass `get_connect_info(socket, :peer_data)`.
  """
  @spec client_ip(Plug.Conn.t() | %{address: :inet.ip_address()} | nil) :: String.t() | nil
  def client_ip(%Plug.Conn{remote_ip: ip}), do: format_ip(ip)
  def client_ip(%{address: ip}), do: format_ip(ip)
  def client_ip(_), do: nil

  defp format_ip(ip) when is_tuple(ip), do: ip |> :inet.ntoa() |> to_string()
  defp format_ip(_), do: nil

  defp join_by_domain(user) do
    Dwarpal.Workspaces.Domains.join_by_domain(user)
  rescue
    error ->
      require Logger
      Logger.error("Dwarpal: join_by_domain failed at sign-in: #{Exception.message(error)}")
      []
  end

  @doc """
  Signs out. Ends this device's session by default.

  ## Options

    * `:all_devices` - end every session of the user. Defaults to `false`.
  """
  def log_out_user(conn, opts \\ []) do
    token = get_session(conn, :user_token)

    if Keyword.get(opts, :all_devices, false) do
      with %{user: %{} = user} <- conn.assigns[:current_scope] || Scope.new() do
        user
        |> Accounts.delete_all_user_session_tokens()
        |> disconnect_sessions()
      end
    end

    if token do
      Accounts.delete_user_session_token(token)
      broadcast_disconnect(live_socket_id(token))
    end

    conn
    |> renew_session()
    |> delete_resp_cookie(remember_me_cookie())
    |> redirect(to: Dwarpal.Config.get([:auth, :signed_out_path]))
  end

  @doc """
  Disconnects the live sockets of revoked sessions. Pass the tokens returned by
  `Dwarpal.Accounts` functions that revoke sessions (password change, magic
  link sign-in, sign out of all devices).
  """
  def disconnect_sessions(tokens) when is_list(tokens) do
    for %UserToken{context: "session", token: hashed} <- tokens do
      broadcast_disconnect(live_socket_id_for_hash(hashed))
    end

    :ok
  end

  @doc """
  Plug that assigns `:current_scope`. The scope has no user when nobody is
  signed in.
  """
  def fetch_current_scope_for_user(conn, _opts) do
    {token, conn} = ensure_user_token(conn)
    user = token && Accounts.get_user_by_session_token(token)
    scope = Dwarpal.Impersonation.apply(Scope.for_user(user), get_session(conn))
    assign(conn, :current_scope, scope)
  end

  @doc """
  Starts viewing the app as `target` (AD-03): records an overlay in the session
  and writes `user.impersonation_started` to the audit log. The operator stays
  signed in as themselves; the next request resolves `current_scope` to the
  target with the operator as `impersonator`.

  Does no permission check of its own — gate the route with the platform
  permission `Dwarpal.Impersonation.permission/0` and validate the target with
  `Dwarpal.Impersonation.ensure_allowed/2` first. Redirect after calling it.
  """
  @spec impersonate(Plug.Conn.t(), Accounts.User.t()) :: Plug.Conn.t()
  def impersonate(conn, %Accounts.User{} = target) do
    operator = operator_user(conn)

    Dwarpal.Audit.log("user.impersonation_started",
      actor: operator,
      ip: client_ip(conn),
      metadata: %{"target_id" => target.id}
    )

    put_session(
      conn,
      Dwarpal.Impersonation.session_key(),
      Dwarpal.Impersonation.overlay(operator, target)
    )
  end

  @doc """
  Leaves an impersonation (AD-03): drops the overlay from the session and writes
  `user.impersonation_stopped` to the audit log. The operator is their own self
  again on the next request. Does nothing when none is active.
  """
  @spec stop_impersonating(Plug.Conn.t()) :: Plug.Conn.t()
  def stop_impersonating(conn) do
    key = Dwarpal.Impersonation.session_key()

    case get_session(conn, key) do
      %{"impersonator_id" => operator_id, "user_id" => target_id} ->
        Dwarpal.Audit.log("user.impersonation_stopped",
          actor: operator_id,
          ip: client_ip(conn),
          metadata: %{"target_id" => target_id}
        )

        delete_session(conn, key)

      _ ->
        conn
    end
  end

  # The operator behind the connection: the impersonator when one is active,
  # otherwise the signed-in user.
  defp operator_user(conn) do
    case conn.assigns[:current_scope] do
      %Scope{impersonator: %{} = operator} -> operator
      %Scope{user: user} -> user
      _ -> nil
    end
  end

  @doc """
  Plug that authenticates an API request from an `Authorization: Bearer` token
  (AT-02, TK-01, TK-02). On success it sets `current_scope` to the authenticated
  principal — a user (a user API token) or a service (a service token, on
  `current_scope.service`) — and an `:api_scopes` assign (a `MapSet`, or `:all`
  for a full-access token); on failure it leaves an anonymous scope and empty
  scopes, so a later `require_authenticated_api/2` rejects the request. Run it on
  an API pipeline in place of `fetch_current_scope_for_user/2`, or alongside it
  when a pipeline accepts both a cookie and a bearer token (AT-03).
  """
  def fetch_api_token(conn, _opts) do
    with ["Bearer " <> raw] <- get_req_header(conn, "authorization"),
         {:ok, scope, scopes} <- authenticate_bearer(raw) do
      conn
      |> assign(:current_scope, scope)
      |> assign(:api_scopes, scopes)
    else
      _ ->
        conn
        |> assign(:current_scope, conn.assigns[:current_scope] || Scope.new())
        |> assign(:api_scopes, conn.assigns[:api_scopes] || MapSet.new())
    end
  end

  defp authenticate_bearer(raw) do
    case Dwarpal.ApiTokens.authenticate(raw) do
      {:ok, user, scopes} ->
        {:ok, Scope.for_user(user), scopes}

      :error ->
        with {:ok, service, scopes} <- Dwarpal.ServiceTokens.authenticate(raw),
             do: {:ok, Scope.for_service(service), scopes}
    end
  end

  @doc """
  Plug for API pipelines: responds `401` with a JSON body when there is no
  authenticated principal (user or service), instead of redirecting to a
  sign-in page.
  """
  def require_authenticated_api(conn, _opts) do
    if Scope.authenticated?(conn.assigns[:current_scope] || Scope.new()) do
      conn
    else
      halt_json(conn, 401, "unauthorized")
    end
  end

  @doc """
  Plug for API pipelines: responds `403` with a JSON body unless the request's
  token carries `scope` (TK-01). A full-access token (`:all`) passes every
  check. Use it as `plug :require_scope, "reports:read"`.
  """
  def require_scope(conn, scope) when is_binary(scope) do
    case conn.assigns[:api_scopes] do
      :all ->
        conn

      %MapSet{} = scopes ->
        if MapSet.member?(scopes, scope),
          do: conn,
          else: halt_json(conn, 403, "insufficient_scope")

      _ ->
        halt_json(conn, 403, "insufficient_scope")
    end
  end

  defp halt_json(conn, status, error) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(%{error: error}))
    |> halt()
  end

  @doc "Plug that redirects signed-in users away from sign-in pages."
  def redirect_if_user_is_authenticated(conn, _opts) do
    if Scope.signed_in?(conn.assigns[:current_scope] || Scope.new()) do
      conn
      |> redirect(to: Dwarpal.Config.get([:auth, :signed_in_path]))
      |> halt()
    else
      conn
    end
  end

  @doc "Plug that sends signed-out visitors to the sign-in page."
  def require_authenticated_user(conn, _opts) do
    if Scope.signed_in?(conn.assigns[:current_scope] || Scope.new()) do
      conn
    else
      conn
      |> put_flash(:error, "You must log in to access this page.")
      |> maybe_store_return_to()
      |> redirect(to: Dwarpal.Config.get([:auth, :sign_in_path]))
      |> halt()
    end
  end

  @doc """
  Returns `path` when it is a path on this site, and `nil` otherwise. Used to
  stop a stored return address from sending users to another host.
  """
  def safe_path(path) when is_binary(path) do
    if Dwarpal.Config.Schema.local_path?(path), do: path
  end

  def safe_path(_), do: nil

  @doc """
  The live socket id for a raw session token, used to disconnect LiveViews on
  sign-out. It is derived from the stored hash, so it can also be rebuilt from
  a deleted token row when signing out of all devices.
  """
  def live_socket_id(raw_token), do: raw_token |> UserToken.hash() |> live_socket_id_for_hash()

  defp live_socket_id_for_hash(hashed_token),
    do: "dwarpal_sessions:" <> Base.url_encode64(hashed_token)

  ## Internals

  defp ensure_user_token(conn) do
    if token = get_session(conn, :user_token) do
      {token, conn}
    else
      conn = fetch_cookies(conn, signed: [remember_me_cookie()])

      if token = conn.cookies[remember_me_cookie()] do
        {token, put_token_in_session(conn, token)}
      else
        {nil, conn}
      end
    end
  end

  defp delete_current_session_token(conn) do
    if token = get_session(conn, :user_token), do: Accounts.delete_user_session_token(token)
  end

  defp put_token_in_session(conn, token) do
    conn
    |> put_session(:user_token, token)
    |> put_session(:live_socket_id, live_socket_id(token))
  end

  defp maybe_write_remember_me_cookie(conn, token, true) do
    max_age = Dwarpal.Config.get([:session, :remember_me_days]) * 24 * 60 * 60

    put_resp_cookie(conn, remember_me_cookie(), token,
      sign: true,
      max_age: max_age,
      same_site: "Lax",
      http_only: true,
      secure: Dwarpal.Config.get([:auth, :secure_cookies])
    )
  end

  defp maybe_write_remember_me_cookie(conn, _token, _remember_me?), do: conn

  # Rotates the session id and drops its data, so nothing set before sign-in
  # or sign-out survives it.
  defp renew_session(conn) do
    conn
    |> configure_session(renew: true)
    |> clear_session()
  end

  defp maybe_store_return_to(%{method: "GET"} = conn),
    do: put_session(conn, :user_return_to, current_path(conn))

  defp maybe_store_return_to(conn), do: conn

  defp remember_me?(%{"remember_me" => value}), do: value in ["true", "on", true]
  defp remember_me?(_), do: false

  defp remember_me_cookie, do: Dwarpal.Config.get([:auth, :remember_me_cookie])

  defp remember_device_days, do: Dwarpal.Config.get([:two_factor, :remember_device_days]) || 0

  defp broadcast_disconnect(socket_id) do
    case Dwarpal.Config.get(:endpoint) do
      nil -> :ok
      endpoint -> endpoint.broadcast(socket_id, "disconnect", %{})
    end
  end
end
