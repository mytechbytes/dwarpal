defmodule Dwarpal.Webhooks do
  @moduledoc """
  Outgoing webhooks (WH-01 to WH-08). A workspace registers addresses and the
  events it wants; your app calls `emit/3`. Needs Oban and `encryption_key`.

      config :dwarpal, webhooks: [events: ["invoice.sent", "invoice.paid"]]
      # and in your Oban config: queues: [webhooks: 5]

      Dwarpal.Webhooks.emit(scope, "invoice.sent", %{"invoice_id" => invoice.id})

  Off until `events` is set. Dwarpal adds `member.joined` and `member.removed`.

  ## What a receiver gets

  A JSON `POST`: your payload plus `event` and `delivery_id`, with these headers
  (`x-dwarpal` is `header_prefix`):

    * `x-dwarpal-event`, `x-dwarpal-delivery` (the same on every retry),
      `x-dwarpal-timestamp` (unix seconds);
    * `x-dwarpal-signature`: `sha256=` and the hex HMAC-SHA256 of
      `"<timestamp>.<body>"` under the endpoint's secret.

  Check the signature and refuse old timestamps. After a secret is rotated, for
  `rotation_hours` the signature is still made with the **old** secret and
  `x-dwarpal-signature-next` with the new one: accept a request when either
  matches, and switch whenever you like inside that time.

  Only public `https` addresses are called, checked when saved and again at each
  delivery, and the connection goes to the address that was checked. Redirects
  are not followed. Payloads should carry ids, not personal data.
  """

  use Gettext, backend: Dwarpal.Gettext

  import Ecto.Query

  alias Dwarpal.{Audit, Config, Crypto, Notifications, Query, Scope, Tenant}
  alias Dwarpal.Webhooks.{Address, Delivery, Endpoint}
  alias Dwarpal.Workspaces.{Membership, Workspace}

  @manage "webhooks:manage"
  @own_events ~w(member.joined member.removed)
  @test_event "webhook.test"
  @timeout 10_000

  defp repo, do: Config.get(:repo)
  defp setting(key), do: Config.get([:webhooks, key])

  @doc "True when events are declared."
  @spec enabled?() :: boolean()
  def enabled?,
    do: setting(:events) != [] and Dwarpal.Tenancy.workspaces?(Dwarpal.Tenancy.current())

  @doc "The events an endpoint can choose."
  @spec events() :: [String.t()]
  def events, do: Enum.uniq(setting(:events) ++ @own_events)

  ## Managing endpoints (needs `webhooks:manage`)

  @doc "The workspace's endpoints, oldest first."
  @spec list_endpoints(Scope.t()) :: [Endpoint.t()]
  def list_endpoints(%Scope{} = scope) do
    Dwarpal.authorize!(scope, @manage)

    read(scope, fn ->
      repo().all(from e in Query.scoped(Endpoint, scope), order_by: [e.inserted_at, e.id])
    end)
  end

  @doc """
  Registers an endpoint from `%{url: _, events: [_]}`. Returns it with its
  secret, which is not shown again.
  """
  @spec create_endpoint(Scope.t(), map()) ::
          {:ok, Endpoint.t(), String.t()} | {:error, :forbidden | Ecto.Changeset.t()}
  def create_endpoint(%Scope{} = scope, attrs) do
    with :ok <- permitted(scope) do
      secret = new_secret()

      changeset =
        %Endpoint{workspace_id: Query.workspace_id!(scope), secret: Crypto.encrypt(secret)}
        |> changeset(attrs)

      case read(scope, fn -> repo().insert(changeset) end) do
        {:ok, endpoint} ->
          audit("webhook.endpoint_created", scope, endpoint)
          {:ok, endpoint, secret}

        error ->
          error
      end
    end
  end

  @doc "Changes `url`, `events` or `enabled`. Switching it on forgets past failures."
  @spec update_endpoint(Scope.t(), Ecto.UUID.t(), map()) ::
          {:ok, Endpoint.t()} | {:error, :forbidden | :not_found | Ecto.Changeset.t()}
  def update_endpoint(%Scope{} = scope, id, attrs) do
    with :ok <- permitted(scope),
         {:ok, endpoint} <- fetch(scope, id),
         {:ok, endpoint} <- read(scope, fn -> repo().update(changeset(endpoint, attrs)) end) do
      audit("webhook.endpoint_updated", scope, endpoint)
      {:ok, endpoint}
    end
  end

  @doc "Removes an endpoint and its deliveries."
  @spec delete_endpoint(Scope.t(), Ecto.UUID.t()) :: :ok | {:error, :forbidden | :not_found}
  def delete_endpoint(%Scope{} = scope, id) do
    with :ok <- permitted(scope),
         {:ok, endpoint} <- fetch(scope, id) do
      read(scope, fn -> repo().delete!(endpoint) end)
      audit("webhook.endpoint_deleted", scope, endpoint)
    end
  end

  @doc "A new secret, returned once. The old one works for `rotation_hours` more."
  @spec rotate_secret(Scope.t(), Ecto.UUID.t()) ::
          {:ok, String.t()} | {:error, :forbidden | :not_found}
  def rotate_secret(%Scope{} = scope, id) do
    with :ok <- permitted(scope),
         {:ok, endpoint} <- fetch(scope, id) do
      secret = new_secret()

      # Rotating again inside the window keeps the secret receivers still have.
      previous =
        if rotating?(endpoint), do: endpoint.previous_secret, else: endpoint.secret

      until =
        DateTime.utc_now(:second) |> DateTime.add(setting(:rotation_hours) * 3600, :second)

      change =
        Ecto.Changeset.change(endpoint,
          secret: Crypto.encrypt(secret),
          previous_secret: previous,
          previous_secret_until: until
        )

      read(scope, fn -> repo().update!(change) end)
      audit("webhook.secret_rotated", scope, endpoint)
      {:ok, secret}
    end
  end

  ## Deliveries

  @doc "The latest deliveries of an endpoint, newest first."
  @spec list_deliveries(Scope.t(), Ecto.UUID.t(), pos_integer()) :: [Delivery.t()]
  def list_deliveries(%Scope{} = scope, endpoint_id, limit \\ 20) do
    Dwarpal.authorize!(scope, @manage)

    read(scope, fn ->
      repo().all(
        from d in Query.scoped(Delivery, scope),
          where: d.endpoint_id == ^endpoint_id,
          order_by: [desc: d.inserted_at, desc: d.id],
          limit: ^limit
      )
    end)
  end

  @doc "Sends a `webhook.test` event to one endpoint."
  @spec send_test(Scope.t(), Ecto.UUID.t()) ::
          {:ok, Delivery.t()} | {:error, :forbidden | :not_found}
  def send_test(%Scope{} = scope, id) do
    with :ok <- permitted(scope),
         {:ok, endpoint} <- fetch(scope, id) do
      read(scope, fn -> {:ok, queue(endpoint, @test_event, %{})} end)
    end
  end

  @doc "Sends a delivery again, with the same delivery id."
  @spec resend(Scope.t(), Ecto.UUID.t()) :: :ok | {:error, :forbidden | :not_found}
  def resend(%Scope{} = scope, delivery_id) do
    with :ok <- permitted(scope),
         {:ok, id} <- cast(delivery_id) do
      read(scope, fn ->
        query = from d in Query.scoped(Delivery, scope), where: d.id == ^id

        case repo().update_all(query, set: [status: "pending", error: nil]) do
          {1, _} -> dispatch(id)
          {0, _} -> {:error, :not_found}
        end
      end)
    end
  end

  @doc """
  Queues one delivery of `event` for each enabled endpoint that chose it. Call it
  inside your own transaction and nothing is sent unless that commits. Returns
  `{:ok, count}`.
  """
  @spec emit(Scope.t() | Workspace.t(), String.t(), map()) :: {:ok, non_neg_integer()}
  def emit(target, event, payload) when is_binary(event) and is_map(payload) do
    cond do
      not enabled?() ->
        {:ok, 0}

      event not in events() ->
        raise ArgumentError, "Dwarpal: #{inspect(event)} is not in webhooks: [events: [...]]"

      true ->
        workspace_id = workspace_id(target)

        Tenant.transaction(workspace_id, fn ->
          repo().all(
            from e in Endpoint,
              where: e.workspace_id == ^workspace_id and e.enabled and ^event in e.events
          )
          |> Enum.map(&queue(&1, event, payload))
          |> length()
        end)
    end
  end

  @doc false
  # Dwarpal's own events (WH-08). Called after the change is saved, so a failure
  # here is logged and does not undo it.
  def emit_own(%Workspace{} = workspace, event, data) do
    if enabled?(), do: emit(workspace, event, Map.put(data, "workspace_id", workspace.id))
    :ok
  rescue
    error ->
      require Logger
      Logger.error("Dwarpal: webhook #{event} was not queued: #{Exception.message(error)}")
      :ok
  end

  @doc """
  Makes one attempt at a delivery. The worker calls it; with `webhooks: [oban:
  false]` you do. `final: true` marks a failure as the last one, which counts
  against the endpoint (WH-06).
  """
  @spec deliver(Ecto.UUID.t(), keyword()) :: :ok | {:error, String.t()} | {:cancel, String.t()}
  def deliver(delivery_id, opts \\ []) do
    case Tenant.system(fn -> load(delivery_id) end) do
      nil ->
        {:cancel, "delivery removed"}

      {delivery, %{enabled: false}} ->
        record(delivery, %{status: "failed", error: "endpoint switched off"})
        {:cancel, "endpoint switched off"}

      {delivery, endpoint} ->
        attempt(delivery, endpoint, Keyword.get(opts, :final, false))
    end
  end

  @doc false
  def prune(days) do
    before = DateTime.add(DateTime.utc_now(), -days * 86_400, :second)

    {count, _} =
      Tenant.system(fn ->
        repo().delete_all(from d in Delivery, where: d.inserted_at < ^before)
      end)

    count
  end

  ## Internals

  defp attempt(delivery, endpoint, final?) do
    case send_request(delivery, endpoint) do
      {:ok, status} ->
        record(delivery, %{status: "delivered", response_status: status, error: nil}, 1)

        Tenant.system(fn ->
          repo().update_all(from(e in Endpoint, where: e.id == ^endpoint.id), set: [failures: 0])
        end)

        :ok

      {:error, status, reason} ->
        state = if final?, do: "failed", else: "pending"
        record(delivery, %{status: state, response_status: status, error: reason}, 1)
        if final?, do: count_failure(endpoint)
        {:error, reason}
    end
  end

  defp send_request(delivery, endpoint) do
    uri = URI.parse(endpoint.url)

    with {:ok, url, connect} <- target(uri),
         {:ok, secret} <- Crypto.decrypt(endpoint.secret) do
      body =
        delivery.payload
        |> Map.merge(%{"event" => delivery.event, "delivery_id" => delivery.id})
        |> Jason.encode!()

      options =
        [
          url: url,
          method: :post,
          body: body,
          headers: headers(delivery, endpoint, secret, body),
          redirect: false,
          retry: false,
          decode_body: false,
          receive_timeout: @timeout,
          connect_options: connect
        ] ++ setting(:req_options)

      case Req.request(options) do
        {:ok, %{status: status}} when status in 200..299 -> {:ok, status}
        {:ok, %{status: status}} -> {:error, status, "receiver answered #{status}"}
        {:error, error} -> {:error, nil, String.slice(Exception.message(error), 0, 255)}
      end
    else
      _ -> {:error, nil, "address not allowed"}
    end
  end

  # The checked address is what is connected to; the name is still used for TLS
  # and the Host header, so a later DNS answer cannot redirect the request.
  defp target(uri) do
    if setting(:allow_insecure) do
      {:ok, URI.to_string(uri), []}
    else
      with %URI{scheme: "https", host: host} when is_binary(host) <- uri,
           {:ok, ip} <- Address.resolve(host) do
        address = ip |> :inet.ntoa() |> to_string()
        inet6 = if tuple_size(ip) == 8, do: [transport_opts: [inet6: true]], else: []
        {:ok, URI.to_string(%{uri | host: address}), [hostname: host] ++ inet6}
      else
        _ -> :error
      end
    end
  end

  defp headers(delivery, endpoint, secret, body) do
    prefix = setting(:header_prefix)
    timestamp = System.os_time(:second)

    signatures =
      with true <- rotating?(endpoint),
           {:ok, previous} <- Crypto.decrypt(endpoint.previous_secret) do
        [
          {"#{prefix}-signature", sign(previous, timestamp, body)},
          {"#{prefix}-signature-next", sign(secret, timestamp, body)}
        ]
      else
        _ -> [{"#{prefix}-signature", sign(secret, timestamp, body)}]
      end

    [
      {"content-type", "application/json"},
      {"#{prefix}-event", delivery.event},
      {"#{prefix}-delivery", delivery.id},
      {"#{prefix}-timestamp", Integer.to_string(timestamp)}
    ] ++ signatures
  end

  @doc "The signature header value for `body` at `timestamp`."
  @spec sign(String.t(), integer(), String.t()) :: String.t()
  def sign(secret, timestamp, body) do
    mac = :crypto.mac(:hmac, :sha256, secret, "#{timestamp}.#{body}")
    "sha256=" <> Base.encode16(mac, case: :lower)
  end

  defp rotating?(%{previous_secret_until: nil}), do: false

  defp rotating?(%{previous_secret_until: until}),
    do: DateTime.compare(until, DateTime.utc_now()) == :gt

  defp queue(endpoint, event, payload) do
    delivery =
      repo().insert!(%Delivery{
        workspace_id: endpoint.workspace_id,
        endpoint_id: endpoint.id,
        event: event,
        payload: payload
      })

    dispatch(delivery.id)
    delivery
  end

  if Code.ensure_loaded?(Oban) do
    defp dispatch(id) do
      if oban = setting(:oban), do: Dwarpal.Webhooks.Worker.enqueue(oban, id)
      :ok
    end
  else
    defp dispatch(_id), do: :ok
  end

  defp load(id) do
    with %Delivery{} = delivery <- repo().get(Delivery, id),
         %Endpoint{} = endpoint <- repo().get(Endpoint, delivery.endpoint_id),
         %Workspace{deleted_at: nil, status: status} when status != "suspended" <-
           repo().get(Workspace, delivery.workspace_id) do
      {delivery, endpoint}
    else
      _ -> nil
    end
  end

  defp record(delivery, changes, attempt \\ 0) do
    changes = Map.put(changes, :attempts, delivery.attempts + attempt)

    Tenant.system(fn ->
      delivery |> Ecto.Changeset.change(changes) |> repo().update!()
    end)
  end

  # WH-06: an endpoint that keeps failing is switched off and the admins told.
  defp count_failure(endpoint) do
    limit = setting(:disable_after)

    {_, rows} =
      Tenant.system(fn ->
        repo().update_all(
          from(e in Endpoint, where: e.id == ^endpoint.id and e.enabled, select: e.failures),
          inc: [failures: 1]
        )
      end)

    with [failures] when failures >= limit <- rows do
      Tenant.system(fn ->
        repo().update_all(from(e in Endpoint, where: e.id == ^endpoint.id), set: [enabled: false])
      end)

      workspace = Tenant.system(fn -> repo().get(Workspace, endpoint.workspace_id) end)

      Audit.log("webhook.endpoint_disabled",
        workspace: workspace,
        metadata: %{"endpoint_id" => endpoint.id, "failures" => failures}
      )

      Notifications.notify(admins(workspace), :webhook_disabled, fn _ ->
        %{
          workspace: workspace,
          title: dgettext("emails", "A webhook was switched off"),
          body:
            dgettext("emails", "%{url} kept failing, so nothing more is sent to it.",
              url: endpoint.url
            ),
          path: Dwarpal.Workspaces.path(workspace, "/webhooks")
        }
      end)
    end
  end

  # Members whose roles grant managing webhooks.
  defp admins(workspace) do
    Tenant.system(fn ->
      custom = Dwarpal.Roles.permission_table(workspace.id)

      repo().all(
        from m in Membership,
          join: u in assoc(m, :user),
          where: m.workspace_id == ^workspace.id and is_nil(m.login_disabled_at),
          where: not is_nil(u.email),
          select: {u, m}
      )
      |> Enum.map(fn {user, member} -> {user, Membership.all_roles(member)} end)
      |> Enum.filter(fn {_user, roles} ->
        permissions = Dwarpal.Permissions.for_roles(roles, custom)
        permissions == :all or MapSet.member?(permissions, @manage)
      end)
      |> Enum.map(&elem(&1, 0))
    end)
  end

  defp changeset(endpoint, attrs) do
    endpoint
    |> Ecto.Changeset.cast(attrs, [:url, :events, :enabled])
    |> Ecto.Changeset.validate_required([:url])
    |> Ecto.Changeset.validate_length(:url, max: 2048)
    |> then(fn changeset ->
      if Ecto.Changeset.get_field(changeset, :events) == [],
        do: Ecto.Changeset.add_error(changeset, :events, "choose at least one"),
        else: changeset
    end)
    |> Ecto.Changeset.validate_subset(:events, events())
    |> Ecto.Changeset.validate_change(:url, fn :url, url ->
      if allowed_url?(url), do: [], else: [url: "must be a public https address"]
    end)
    |> then(fn changeset ->
      if Ecto.Changeset.get_change(changeset, :enabled),
        do: Ecto.Changeset.put_change(changeset, :failures, 0),
        else: changeset
    end)
  end

  defp allowed_url?(url) do
    case URI.new(url) do
      {:ok, %URI{host: host, userinfo: nil} = uri} when is_binary(host) and host != "" ->
        target(uri) != :error

      _ ->
        false
    end
  end

  defp permitted(scope),
    do: if(Scope.permitted?(scope, @manage), do: :ok, else: {:error, :forbidden})

  defp read(scope, fun) do
    {:ok, result} = Tenant.transaction(scope, fun)
    result
  end

  defp cast(id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> {:ok, uuid}
      :error -> {:error, :not_found}
    end
  end

  defp fetch(scope, id) do
    with {:ok, id} <- cast(id),
         %Endpoint{} = endpoint <-
           read(scope, fn ->
             repo().one(from e in Query.scoped(Endpoint, scope), where: e.id == ^id)
           end) do
      {:ok, endpoint}
    else
      _ -> {:error, :not_found}
    end
  end

  defp workspace_id(%Scope{} = scope), do: Query.workspace_id!(scope)
  defp workspace_id(%Workspace{id: id}), do: id

  defp new_secret,
    do: "whsec_" <> Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)

  defp audit(action, scope, endpoint) do
    Audit.log(action,
      workspace: scope.workspace,
      actor: scope.user,
      metadata: %{"endpoint_id" => endpoint.id}
    )
  end
end
