defmodule Dwarpal.ApiKeys do
  @moduledoc """
  Keys a workspace's own servers call your API with (TK-13 to TK-18).

      config :dwarpal, api_keys: [scopes: ["inquiry:create"]]

      pipeline :workspace_api do
        plug :accepts, ["json"]
        plug :require_api_key, "inquiry:create"   # import Dwarpal.ApiKeys
      end

  Off until `scopes` lists the permissions a key may hold. A request gets a
  `%Dwarpal.Scope{}` with the key's workspace, those permissions and **no
  user**, so `Dwarpal.can?/2`, `Dwarpal.Query` and row-level security work as
  for anyone else in that workspace.

  ## Two kinds

    * `:bearer` - `authorization: Bearer dwk_...`. Stored hashed.
    * `:signed` - three headers, `x-dwarpal-key` (the key id),
      `x-dwarpal-timestamp` (unix seconds) and `x-dwarpal-signature`, made by
      `sign/5`: it covers the method, path, query, timestamp and body. The
      secret never travels. A timestamp more than five minutes off is refused.
      Stored encrypted, so it needs `encryption_key`. `header_prefix` changes
      `x-dwarpal`.

  The older `sha256=` signature covers the timestamp and body only, so it can be
  replayed against another method or path. It is still accepted until you set
  `api_keys: [accept_legacy_signatures: false]`; do that once every caller sends
  `v2=`.

  A signature covers the exact bytes of the body, so keep them when parsing:

      plug Plug.Parsers, ..., body_reader: {Dwarpal.ApiKeys, :read_body, []}

  Keys of a suspended or deleted workspace stop working. Each key is rate
  limited (`rate_limits: [api_key: {120, :minute}]`).

  To answer refusals your own way, call `authenticate/1` in a plug of yours in
  place of `require_api_key`.
  """

  import Ecto.Query
  import Plug.Conn

  alias Dwarpal.{Audit, Config, Crypto, Query, RateLimit, Scope, Tenant}
  alias Dwarpal.ApiKeys.ApiKey
  alias Dwarpal.Workspaces.Workspace

  @manage "api_keys:manage"
  @tolerance 300
  @touch_seconds 60
  @raw_body :dwarpal_raw_body

  defp repo, do: Config.get(:repo)
  defp setting(key), do: Config.get([:api_keys, key])

  @doc "True when at least one scope is declared."
  @spec enabled?() :: boolean()
  def enabled?,
    do: setting(:scopes) != [] and Dwarpal.Tenancy.workspaces?(Dwarpal.Tenancy.current())

  @doc "The kinds of key that may be made."
  @spec modes() :: [:bearer | :signed]
  def modes, do: setting(:modes)

  ## Managing (needs `api_keys:manage`)

  @doc "The declared scopes this person may put on a key: those they hold."
  @spec grantable_scopes(Scope.t()) :: [String.t()]
  def grantable_scopes(%Scope{} = scope),
    do: Enum.filter(setting(:scopes), &Scope.permitted?(scope, &1))

  @doc "The workspace's keys, by name."
  @spec list(Scope.t()) :: [ApiKey.t()]
  def list(%Scope{} = scope) do
    Dwarpal.authorize!(scope, @manage)

    read(scope, fn ->
      repo().all(from k in Query.scoped(ApiKey, scope), order_by: [k.name, k.id])
    end)
  end

  @doc """
  Makes a key from `%{name: _, scopes: [_], mode: "bearer" | "signed",
  expires_in_days: n}`. Returns it with its secret, which is not shown again.
  """
  @spec create(Scope.t(), map()) ::
          {:ok, ApiKey.t(), String.t()} | {:error, :forbidden | Ecto.Changeset.t()}
  def create(%Scope{} = scope, attrs) do
    with :ok <- permitted(scope) do
      attrs = Map.new(attrs, fn {k, v} -> {to_string(k), v} end)
      mode = to_string(attrs["mode"] || hd(modes()))
      secret = if mode == "signed", do: random("sk_", 32), else: random("dwk_", 32)

      changeset =
        %ApiKey{workspace_id: Query.workspace_id!(scope), key_id: random("ak_", 12)}
        |> Ecto.Changeset.cast(attrs, [:name, :scopes])
        |> Ecto.Changeset.put_change(:mode, mode)
        |> validate(grantable_scopes(scope))
        |> put_secret(mode, secret)
        |> put_expiry(attrs["expires_in_days"])

      case read(scope, fn -> repo().insert(changeset) end) do
        {:ok, key} ->
          audit("api_key.created", scope, key)
          {:ok, key, secret}

        error ->
          error
      end
    end
  end

  @doc """
  Changes a key's `name` or `scopes`. New scopes must be ones this person may
  grant, and so must the ones the key holds now when they are changed.
  """
  @spec update(Scope.t(), Ecto.UUID.t(), map()) ::
          {:ok, ApiKey.t()} | {:error, :forbidden | :not_found | Ecto.Changeset.t()}
  def update(%Scope{} = scope, id, attrs) do
    with :ok <- permitted(scope),
         {:ok, key} <- fetch(scope, id),
         changeset = update_changeset(scope, key, attrs),
         :ok <- within_reach(scope, key, changeset),
         {:ok, key} <- read(scope, fn -> repo().update(changeset) end) do
      audit("api_key.updated", scope, key)
      {:ok, key}
    end
  end

  defp update_changeset(scope, key, attrs) do
    key
    |> Ecto.Changeset.cast(Map.new(attrs, fn {k, v} -> {to_string(k), v} end), [:name, :scopes])
    |> validate(grantable_scopes(scope))
  end

  defp within_reach(scope, key, changeset) do
    if Ecto.Changeset.get_change(changeset, :scopes) == nil or
         Enum.all?(key.scopes, &Scope.permitted?(scope, &1)),
       do: :ok,
       else: {:error, :forbidden}
  end

  @doc "Switches a key off or on. Off takes effect at once."
  @spec set_enabled(Scope.t(), Ecto.UUID.t(), boolean()) ::
          {:ok, ApiKey.t()} | {:error, :forbidden | :not_found}
  def set_enabled(%Scope{} = scope, id, enabled?) when is_boolean(enabled?) do
    with :ok <- permitted(scope),
         {:ok, key} <- fetch(scope, id) do
      key = read(scope, fn -> repo().update!(Ecto.Changeset.change(key, enabled: enabled?)) end)
      audit(if(enabled?, do: "api_key.enabled", else: "api_key.disabled"), scope, key)
      {:ok, key}
    end
  end

  @doc "Removes a key."
  @spec delete(Scope.t(), Ecto.UUID.t()) :: :ok | {:error, :forbidden | :not_found}
  def delete(%Scope{} = scope, id) do
    with :ok <- permitted(scope),
         {:ok, key} <- fetch(scope, id) do
      read(scope, fn -> repo().delete!(key) end)
      audit("api_key.deleted", scope, key)
    end
  end

  @doc """
  Brings in a signing key made elsewhere, keeping its id and secret so its
  owner changes nothing. For a migration script; it checks no one's permission.
  `attrs`: `name`, `key_id`, `secret`, `scopes`, and optionally `enabled`.
  """
  @spec import_signed_key(Workspace.t(), map()) ::
          {:ok, ApiKey.t()} | {:error, Ecto.Changeset.t()}
  def import_signed_key(%Workspace{} = workspace, %{key_id: key_id, secret: secret} = attrs) do
    changeset =
      %ApiKey{workspace_id: workspace.id, mode: "signed", key_id: key_id}
      |> Ecto.Changeset.cast(attrs, [:name, :scopes, :enabled])
      |> validate(setting(:scopes))
      |> put_secret("signed", secret)

    with {:ok, key} <- Tenant.system(fn -> repo().insert(changeset) end) do
      Audit.log("api_key.imported", workspace: workspace, metadata: %{"api_key_id" => key.id})
      {:ok, key}
    end
  end

  ## Signing

  @doc """
  The signature header for a request: `v2=` and the hex HMAC-SHA256, keyed by
  the key's secret, of these lines joined with newlines: `v2`, the timestamp,
  the method in capitals, the path, the query string (empty if none, without
  the `?`) and the body.

  `url` is a path or a full URL, written as it is sent.

      sign(secret, System.os_time(:second), "POST", "/api/invoices?draft=1", body)
  """
  @spec sign(String.t(), integer(), String.t(), String.t(), iodata()) :: String.t()
  def sign(secret, timestamp, method, url, body) do
    %URI{path: path, query: query} = URI.parse(url)
    mac(secret, timestamp, method, path || "/", query || "", body)
  end

  defp mac(secret, timestamp, method, path, query, body) do
    head = ["v2", to_string(timestamp), String.upcase(method), path, query]
    signed = [Enum.intersperse(head, "\n"), "\n", body]
    "v2=" <> Base.encode16(:crypto.mac(:hmac, :sha256, secret, signed), case: :lower)
  end

  # What the signature that was sent should have been.
  defp expected("v2=" <> _, secret, ts, conn, body),
    do: mac(secret, ts, conn.method, conn.request_path, conn.query_string, body)

  defp expected(_legacy, secret, ts, _conn, body) do
    if setting(:accept_legacy_signatures), do: Dwarpal.Webhooks.sign(secret, ts, body)
  end

  ## Authenticating

  @doc """
  A plug: `plug :require_api_key` or `plug :require_api_key, "inquiry:create"`.
  Assigns `:current_scope`, or answers 401, 403 (missing scope) or 429.
  """
  @spec require_api_key(Plug.Conn.t(), String.t() | term()) :: Plug.Conn.t()
  def require_api_key(conn, needed) do
    case authenticate(conn) do
      {:ok, conn, key, workspace} ->
        admit(conn, scope(key, workspace), needed)

      {:error, {:rate_limited, seconds}} ->
        conn
        |> put_resp_header("retry-after", Integer.to_string(seconds))
        |> refuse(429, "rate_limited")

      {:error, reason} ->
        refuse(conn, 401, Atom.to_string(reason))
    end
  end

  @doc """
  Who is calling, without answering the request: checks the bearer key or the
  signature and counts against the key's rate limit. It checks no permission;
  use `scope/2` with `Dwarpal.can?/2` for that.

      case Dwarpal.ApiKeys.authenticate(conn) do
        {:ok, conn, key, workspace} ->
          assign(conn, :current_scope, Dwarpal.ApiKeys.scope(key, workspace))

        {:error, :stale} ->
          refuse(conn, "stale_timestamp")

        {:error, _reason} ->
          refuse(conn, "unauthorized")
      end

  The `conn` returned has had its body read, if it had not been.
  """
  @spec authenticate(Plug.Conn.t()) ::
          {:ok, Plug.Conn.t(), ApiKey.t(), Workspace.t()}
          | {:error, :stale | :unauthorized | {:rate_limited, pos_integer()}}
  def authenticate(conn) do
    with {:ok, conn, key, workspace} <- identify(conn),
         :ok <- RateLimit.check(:api_key, key: key.id) do
      touch(key)
      {:ok, conn, key, workspace}
    end
  end

  @doc "The scope of a key: its workspace, its permissions and no user."
  @spec scope(ApiKey.t(), Workspace.t()) :: Scope.t()
  def scope(%ApiKey{} = key, %Workspace{} = workspace) do
    Scope.new(
      workspace: workspace,
      permissions: key.scopes,
      apps: Tenant.system(fn -> Dwarpal.Apps.load_enabled(workspace.id) end)
    )
  end

  @doc false
  # For `Plug.Parsers`, so a signature can be checked against what was sent.
  def read_body(conn, opts) do
    case Plug.Conn.read_body(conn, opts) do
      {status, chunk, conn} when status in [:ok, :more] ->
        {status, chunk, put_private(conn, @raw_body, [conn.private[@raw_body] || "", chunk])}

      error ->
        error
    end
  end

  defp identify(conn) do
    prefix = setting(:header_prefix)

    cond do
      not enabled?() ->
        {:error, :unauthorized}

      match?(["Bearer dwk_" <> _], get_req_header(conn, "authorization")) ->
        ["Bearer " <> secret] = get_req_header(conn, "authorization")

        conn
        |> found(find(secret_hash: hash(secret), mode: "bearer"))

      true ->
        with [key_id] <- get_req_header(conn, "#{prefix}-key"),
             [timestamp] <- get_req_header(conn, "#{prefix}-timestamp"),
             [signature] <- get_req_header(conn, "#{prefix}-signature") do
          signed(conn, key_id, timestamp, signature)
        else
          _ -> {:error, :unauthorized}
        end
    end
  end

  defp signed(conn, key_id, timestamp, signature) do
    with {ts, ""} <- Integer.parse(timestamp),
         {:fresh, true} <- {:fresh, abs(System.os_time(:second) - ts) <= @tolerance},
         {key, workspace} <- find(key_id: key_id, mode: "signed"),
         {:ok, secret} <- Crypto.decrypt(key.secret_encrypted),
         {:ok, body, conn} <- raw_body(conn),
         signature = String.downcase(signature),
         expected when is_binary(expected) <- expected(signature, secret, ts, conn, body),
         true <- Plug.Crypto.secure_compare(expected, signature) do
      found(conn, {key, workspace})
    else
      {:fresh, false} -> {:error, :stale}
      _ -> {:error, :unauthorized}
    end
  end

  defp raw_body(conn) do
    case conn.private[@raw_body] do
      nil ->
        case Plug.Conn.read_body(conn) do
          {:ok, body, conn} -> {:ok, body, conn}
          _ -> :error
        end

      chunks ->
        {:ok, IO.iodata_to_binary(chunks), conn}
    end
  end

  defp found(conn, {%ApiKey{} = key, workspace}), do: {:ok, conn, key, workspace}
  defp found(_conn, nil), do: {:error, :unauthorized}

  # Only a key that may be used now, of a workspace that is in use.
  defp find(by) do
    now = DateTime.utc_now()

    Tenant.system(fn ->
      repo().one(
        from k in ApiKey,
          join: w in Workspace,
          on: w.id == k.workspace_id,
          where: ^by,
          where: k.enabled and (is_nil(k.expires_at) or k.expires_at > ^now),
          where: is_nil(w.deleted_at) and w.status != "suspended",
          select: {k, w}
      )
    end)
  end

  defp admit(conn, scope, needed) do
    if is_binary(needed) and not Dwarpal.can?(scope, needed),
      do: refuse(conn, 403, "forbidden"),
      else: assign(conn, :current_scope, scope)
  end

  defp refuse(conn, status, reason) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(%{error: reason}))
    |> halt()
  end

  defp touch(%ApiKey{id: id, last_used_at: last}) do
    now = DateTime.utc_now(:second)

    if is_nil(last) or DateTime.diff(now, last) >= @touch_seconds do
      Tenant.system(fn ->
        repo().update_all(from(k in ApiKey, where: k.id == ^id), set: [last_used_at: now])
      end)
    end
  end

  ## Helpers

  defp validate(changeset, allowed) do
    changeset
    |> Ecto.Changeset.validate_required([:name])
    |> Ecto.Changeset.validate_length(:name, max: 80)
    |> Ecto.Changeset.validate_inclusion(:mode, Enum.map(modes(), &to_string/1))
    |> Ecto.Changeset.validate_subset(:scopes, allowed)
    |> then(fn changeset ->
      if Ecto.Changeset.get_field(changeset, :scopes) == [],
        do: Ecto.Changeset.add_error(changeset, :scopes, "choose at least one"),
        else: changeset
    end)
    |> Ecto.Changeset.unique_constraint(:key_id)
  end

  defp put_secret(changeset, mode, secret) do
    hint = String.slice(secret, -4, 4)

    stored =
      case mode do
        "signed" -> if Crypto.configured?(), do: %{secret_encrypted: Crypto.encrypt(secret)}
        _ -> %{secret_hash: hash(secret)}
      end

    if stored,
      do: Ecto.Changeset.change(changeset, Map.put(stored, :secret_hint, hint)),
      else: Ecto.Changeset.add_error(changeset, :mode, "needs encryption_key")
  end

  defp put_expiry(changeset, days) do
    case Integer.parse(to_string(days || "")) do
      {days, ""} when days > 0 and days <= 3650 ->
        at = DateTime.utc_now(:second) |> DateTime.add(days * 86_400, :second)
        Ecto.Changeset.put_change(changeset, :expires_at, at)

      _ when days in [nil, ""] ->
        changeset

      _ ->
        Ecto.Changeset.add_error(changeset, :expires_at, "is not a number of days")
    end
  end

  defp random(prefix, bytes),
    do: prefix <> Base.url_encode64(:crypto.strong_rand_bytes(bytes), padding: false)

  defp hash(secret), do: :crypto.hash(:sha256, secret)

  defp permitted(scope),
    do: if(Scope.permitted?(scope, @manage), do: :ok, else: {:error, :forbidden})

  defp read(scope, fun) do
    {:ok, result} = Tenant.transaction(scope, fun)
    result
  end

  defp fetch(scope, id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %ApiKey{} = key <-
           read(scope, fn ->
             repo().one(from k in Query.scoped(ApiKey, scope), where: k.id == ^id)
           end) do
      {:ok, key}
    else
      _ -> {:error, :not_found}
    end
  end

  defp audit(action, scope, key) do
    Audit.log(action,
      workspace: scope.workspace,
      actor: scope.user,
      metadata: %{"api_key_id" => key.id}
    )
  end
end
