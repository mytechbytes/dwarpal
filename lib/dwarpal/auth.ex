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
  import Dwarpal.Web.Translate, only: [gettext: 1]

  alias Dwarpal.{Accounts, Scope}
  alias Dwarpal.Accounts.UserToken
  alias Dwarpal.Workspaces.CustomDomains
  alias Dwarpal.Workspaces.Resolver.Subdomain

  @doc """
  Signs the user in: creates a session token, rotates the session and redirects.

  `params` may hold `"remember_me" => "true"`. The user is sent back to the
  page they were trying to reach, or to `auth.signed_in_path`.

  With workspaces on subdomains, sign-in started on one ends on it, although a
  provider and an emailed link always come back to the main host. Share the
  session cookie between the hosts for this.
  """
  def log_in_user(conn, user, params \\ %{}) do
    destination = destination(conn)

    conn
    |> create_session(user, remember_me?(params))
    |> redirect(destination)
  end

  @pending_two_factor_key :pending_two_factor
  @sign_in_host_key :dwarpal_sign_in_host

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
  after the code checks out when the user asked to be remembered. A new password
  or a new two-factor setup forgets the device. The cookie only
  skips the second factor; the first factor is still required, so a stolen cookie
  is not enough to sign in.
  """
  @spec trust_device(Plug.Conn.t(), Accounts.User.t()) :: Plug.Conn.t()
  def trust_device(conn, %Accounts.User{} = user) do
    put_resp_cookie(conn, @trusted_device_cookie, device_value(user),
      sign: true,
      max_age: remember_device_days() * 24 * 60 * 60,
      same_site: "Lax",
      http_only: true,
      secure: Dwarpal.Config.get([:auth, :secure_cookies])
    )
  end

  @doc "True when this browser holds a valid, unexpired trusted-device cookie for `user`."
  @spec device_trusted?(Plug.Conn.t(), Accounts.User.t()) :: boolean()
  def device_trusted?(conn, %Accounts.User{} = user) do
    if remember_device_offered?() do
      conn = fetch_cookies(conn, signed: [@trusted_device_cookie])
      conn.cookies[@trusted_device_cookie] == device_value(user)
    else
      false
    end
  end

  # Changes with the password and with each new two-factor setup, so either one
  # ends every remembered device.
  defp device_value(%Accounts.User{id: id} = user),
    do: id <> ":" <> Dwarpal.TwoFactor.device_stamp(user)

  @doc """
  Records, in the session, that `user` has passed the first factor and now owes a
  second one. Keeps their remember-me choice. No session token is created yet, so
  the user is not signed in; redirect to your challenge page.
  """
  @spec start_two_factor(Plug.Conn.t(), Accounts.User.t(), map()) :: Plug.Conn.t()
  def start_two_factor(conn, %Accounts.User{} = user, params \\ %{}) do
    sso_workspace_id = get_session(conn, :dwarpal_sso_workspace)

    conn
    |> delete_session(:dwarpal_sso_workspace)
    |> put_session(@pending_two_factor_key, %{
      "user_id" => user.id,
      "remember_me" => remember_me?(params),
      "at" => System.system_time(:second),
      "sso_workspace_id" => sso_workspace_id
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
         true <-
           System.system_time(:second) - at <=
             Dwarpal.Config.get([:tokens, :two_factor_ttl_seconds]),
         %Accounts.User{} = user <- Accounts.get_user(id),
         # Too many wrong codes: sign in again from the start.
         false <- Dwarpal.TwoFactor.locked?(user) do
      user
    else
      _ -> nil
    end
  end

  # True when a sign-in waiting for its code is held because of too many wrong
  # ones, so the person can be told why they are back at the start.
  @doc false
  def two_factor_locked?(conn) do
    with %{"user_id" => id} <- get_session(conn, @pending_two_factor_key),
         %Accounts.User{} = user <- Accounts.get_user(id) do
      Dwarpal.TwoFactor.locked?(user)
    else
      _ -> false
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
    destination = destination(conn)
    conn = delete_session(conn, @pending_two_factor_key)

    case Accounts.get_user(pending["user_id"]) do
      %Accounts.User{} = user ->
        conn
        |> put_session(:dwarpal_sso_workspace, pending["sso_workspace_id"])
        |> create_session(user, pending["remember_me"] == true)
        |> redirect(destination)

      _ ->
        redirect(conn, to: Dwarpal.Config.get([:auth, :sign_in_path]))
    end
  end

  @doc """
  Signs the user in without redirecting. The session is rotated and any
  session of a previous user on this connection is ended. An account waiting
  to be deleted is kept: signing in cancels the deletion, and the flash says
  so when the connection has one.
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

    {conn, user} = keep_account(conn, user)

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
  as `Dwarpal.Plug.ClientIP`. In a LiveView, pass the socket while mounting.
  """
  @spec client_ip(
          Plug.Conn.t()
          | Phoenix.LiveView.Socket.t()
          | %{address: :inet.ip_address()}
          | nil
        ) :: String.t() | nil
  def client_ip(%Plug.Conn{remote_ip: ip}), do: format_ip(ip)

  def client_ip(%Phoenix.LiveView.Socket{} = socket) do
    headers = Phoenix.LiveView.get_connect_info(socket, :x_headers)

    case Dwarpal.Plug.ClientIP.from_headers(headers) do
      nil -> client_ip(Phoenix.LiveView.get_connect_info(socket, :peer_data))
      ip -> format_ip(ip)
    end
  end

  def client_ip(%{address: ip}), do: format_ip(ip)
  def client_ip(_), do: nil

  # Says once when a proxy names the visitor and nothing reads it: everyone then
  # shares the proxy's address in rate limits and the audit log.
  defp warn_ignored_forwarding(%Plug.Conn{private: %{dwarpal_client_ip: true}}), do: :ok

  defp warn_ignored_forwarding(%Plug.Conn{remote_ip: ip} = conn) do
    key = {__MODULE__, :forwarding_warned}

    if get_req_header(conn, "x-forwarded-for") != [] and Dwarpal.Plug.ClientIP.private?(ip) and
         not :persistent_term.get(key, false) do
      :persistent_term.put(key, true)

      require Logger

      Logger.warning(
        "Dwarpal: requests carry x-forwarded-for but come from a private address, so " <>
          "every visitor shares it. Add Dwarpal.Plug.ClientIP to the endpoint."
      )
    end

    :ok
  end

  defp format_ip(ip) when is_tuple(ip), do: ip |> :inet.ntoa() |> to_string()
  defp format_ip(_), do: nil

  # ID-16: coming back during the grace window keeps the account.
  defp keep_account(conn, user) do
    with true <- Accounts.deletion_scheduled?(user),
         {:ok, user} <- Accounts.cancel_account_deletion(user) do
      {put_kept_flash(conn), user}
    else
      _ -> {conn, user}
    end
  end

  # `create_session/3` also serves pipelines that fetch no flash.
  defp put_kept_flash(%{assigns: %{flash: _}} = conn) do
    put_flash(conn, :info, gettext("Welcome back! Your account deletion was cancelled."))
  end

  defp put_kept_flash(conn), do: conn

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
    warn_ignored_forwarding(conn)
    {token, conn} = ensure_user_token(conn)
    user = token && Accounts.get_user_by_session_token(token)
    scope = Dwarpal.Impersonation.apply(Scope.for_user(user), get_session(conn))
    conn = if user, do: conn, else: remember_sign_in_page_host(conn)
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

        conn
        |> announce_stop(operator_id)
        |> delete_session(key)

      _ ->
        conn
    end
  end

  # Tells this session's other open pages. Sent as late as possible, so the
  # browser is about to have the cookie without the overlay.
  defp announce_stop(conn, operator_id) do
    case get_session(conn, :user_token) do
      nil ->
        conn

      token ->
        register_before_send(conn, fn conn ->
          Dwarpal.Events.impersonation_stopped(operator_id, live_socket_id(token))
          conn
        end)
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
      # There is no role to choose from in a token request (see `load_scope/3`).
      |> put_private(:dwarpal_api_token, true)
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
  Plug for API pipelines: responds `401` with a JSON body unless the request is
  authenticated, and `403` unless the token may be used here.

  A full-access token may be used anywhere. A token limited to scopes may be
  used only where the route says which scope it takes, or that any token will
  do. Say it on the route, or on the plug:

      get "/reports", ReportController, :index, private: %{dwarpal_scope: "reports:read"}
      get "/me", MeController, :show, private: %{dwarpal_scope: :any}

      plug :require_authenticated_api, scope: "reports:read"
      plug :require_authenticated_api, any_token: true

  A token with no scopes at all passes where no scope is named. A
  `require_scope/2` that runs later does not count, since this plug cannot see
  it. `api_tokens: [strict_scopes: false]` lets limited tokens through unnamed
  routes, as before 3.0.
  """
  def require_authenticated_api(conn, opts) do
    cond do
      not Scope.authenticated?(conn.assigns[:current_scope] || Scope.new()) ->
        halt_json(conn, 401, "unauthorized")

      token_fits?(conn.assigns[:api_scopes], named_scope(conn, opts)) ->
        conn

      true ->
        halt_json(conn, 403, "insufficient_scope")
    end
  end

  defp named_scope(conn, opts) do
    cond do
      scope = opts[:scope] -> scope
      opts[:any_token] -> :any
      true -> conn.private[:dwarpal_scope]
    end
  end

  # No token (a session) and a full-access token are not limited.
  defp token_fits?(limit, _named) when limit in [nil, :all], do: true
  defp token_fits?(_scopes, :any), do: true

  defp token_fits?(scopes, nil),
    do: MapSet.size(scopes) == 0 or not Dwarpal.Config.get([:api_tokens, :strict_scopes])

  defp token_fits?(scopes, named), do: MapSet.member?(scopes, named)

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

  defp maybe_store_return_to(%{method: "GET"} = conn) do
    conn
    |> put_session(:user_return_to, current_path(conn))
    |> remember_sign_in_host()
  end

  defp maybe_store_return_to(conn), do: conn

  # The host sign-in starts on, kept while it is a workspace's subdomain. The
  # provider buttons and the emailed link are reached from these pages.
  defp remember_sign_in_page_host(%{method: "GET"} = conn) do
    if conn.request_path in [Dwarpal.Config.get([:auth, :sign_in_path]), "/users/register"],
      do: remember_sign_in_host(conn),
      else: conn
  end

  defp remember_sign_in_page_host(conn), do: conn

  defp remember_sign_in_host(conn) do
    host = String.downcase(conn.host)
    base = Dwarpal.Config.get([:workspace, :subdomain, :base])

    cond do
      CustomDomains.own_host?(host) and host != String.downcase(base) ->
        put_session(conn, @sign_in_host_key, host)

      get_session(conn, @sign_in_host_key) ->
        delete_session(conn, @sign_in_host_key)

      true ->
        conn
    end
  end

  # Where a finished sign-in goes, as options for `redirect/2`.
  defp destination(conn) do
    path = safe_path(get_session(conn, :user_return_to))
    host = get_session(conn, @sign_in_host_key)

    if host && host != String.downcase(conn.host) do
      path = path || Dwarpal.Config.get([:workspace, :dashboard_path])
      [external: Subdomain.origin_for(host) <> path]
    else
      [to: path || Dwarpal.Config.get([:auth, :signed_in_path])]
    end
  end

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
