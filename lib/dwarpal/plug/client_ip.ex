defmodule Dwarpal.Plug.ClientIP do
  @moduledoc """
  Finds the visitor's address behind reverse proxies, so that rate limits and
  the audit log see each visitor and not the proxy.

  Run it around the whole endpoint, so that LiveView sockets get the same
  answer as requests:

      defmodule MyAppWeb.Endpoint do
        use Phoenix.Endpoint, otp_app: :my_app

        def call(conn, opts) do
          client_ip = Dwarpal.Plug.ClientIP.init(trusted: [:private])
          conn |> Dwarpal.Plug.ClientIP.call(client_ip) |> super(opts)
        end

        socket "/live", Phoenix.LiveView.Socket,
          websocket: [connect_info: [:peer_data, :x_headers, session: @session_options]],
          longpoll: [connect_info: [:peer_data, :x_headers, session: @session_options]]
      end

  It sets `conn.remote_ip`. In a LiveView, `Dwarpal.Auth.client_ip(socket)`
  reads the same address while mounting, given `:x_headers` as above.

  ## Which headers are believed

  Anyone can send a forwarded header, so one counts only when the connection
  comes from an address you trust:

    * from a trusted address, the **last** `x-forwarded-for` entry is who
      connected to your proxy. Earlier entries can be written by the client and
      are never read.
    * `:header`, such as `"cf-connecting-ip"`, is read only when the address
      found that way belongs to the service that sets it: an entry of
      `:trusted` other than `:private`. With none, it is read from your own
      proxy.

  ## Options

    * `:trusted` - `:private` (loopback and private networks, where your own
      proxy is), `:cloudflare`, or ranges such as `"203.0.113.0/24"`. Default
      `[:private]`.
    * `:header` - a header that carries the visitor's address. None by default.
    * `:cloudflare_ranges` - replaces the shipped list of Cloudflare's ranges,
      which was copied from <https://www.cloudflare.com/ips/> on 2026-12-27.

  Behind Cloudflare and then your own proxy:

      Dwarpal.Plug.ClientIP.init(
        trusted: [:private, :cloudflare],
        header: "cf-connecting-ip"
      )
  """

  @behaviour Plug

  import Bitwise

  # The header LiveView reads (it sees only `x-` headers). Its value carries a
  # secret of this node, so what a client sends under the name counts for nothing.
  @forwarded "x-client-ip"

  @private ~w(127.0.0.0/8 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 ::1/128 fc00::/7)

  @cloudflare ~w(
    173.245.48.0/20 103.21.244.0/22 103.22.200.0/22 103.31.4.0/22 141.101.64.0/18
    108.162.192.0/18 190.93.240.0/20 188.114.96.0/20 197.234.240.0/22 198.41.128.0/17
    162.158.0.0/15 104.16.0.0/13 104.24.0.0/14 172.64.0.0/13 131.0.72.0/22
    2400:cb00::/32 2606:4700::/32 2803:f800::/32 2405:b500::/32 2405:8100::/32
    2a06:98c0::/29 2c0f:f248::/32
  )

  @impl Plug
  def init(opts) do
    trusted = Keyword.get(opts, :trusted, [:private])
    cloudflare = Keyword.get(opts, :cloudflare_ranges, @cloudflare)

    ranges = fn
      :private -> parse(@private)
      :cloudflare -> parse(cloudflare)
      cidr -> parse([cidr])
    end

    %{
      trusted: Enum.flat_map(trusted, ranges),
      edges: trusted |> Enum.reject(&(&1 == :private)) |> Enum.flat_map(ranges),
      header: opts[:header] && String.downcase(opts[:header])
    }
  end

  @impl Plug
  def call(conn, config) do
    ip = resolve(conn, config)

    %{conn | remote_ip: ip}
    |> Plug.Conn.put_req_header(@forwarded, secret() <> " " <> format(ip))
    |> Plug.Conn.put_private(:dwarpal_client_ip, true)
  end

  @doc false
  # The address this plug handed to a socket in `:x_headers`, or nil.
  def from_headers(headers) do
    with {@forwarded, value} <- List.keyfind(headers || [], @forwarded, 0),
         [given, ip] <- String.split(value, " ", parts: 2),
         true <- Plug.Crypto.secure_compare(given, secret()),
         {:ok, address} <- parse_address(ip) do
      address
    else
      _ -> nil
    end
  end

  @doc false
  def private?(ip), do: within?(ip, parse(@private))

  defp resolve(%Plug.Conn{remote_ip: peer} = conn, config) do
    if within?(peer, config.trusted) do
      hop = last_hop(conn, peer, config.edges)
      from_header(conn, hop, config) || hop
    else
      peer
    end
  end

  # A peer that is the edge service itself is the last hop: it has no proxy of
  # ours in front of it to have written the list.
  defp last_hop(conn, peer, edges) do
    with false <- within?(peer, edges),
         [_ | _] = values <- Plug.Conn.get_req_header(conn, "x-forwarded-for"),
         {:ok, hop} <-
           values |> List.last() |> String.split(",") |> List.last() |> parse_address() do
      hop
    else
      _ -> peer
    end
  end

  defp from_header(_conn, _hop, %{header: nil}), do: nil

  defp from_header(conn, hop, %{header: header, edges: edges}) do
    with true <- edges == [] or within?(hop, edges),
         [value] <- Plug.Conn.get_req_header(conn, header),
         {:ok, address} <- parse_address(value) do
      address
    else
      _ -> nil
    end
  end

  defp secret do
    case :persistent_term.get(__MODULE__, nil) do
      nil ->
        :persistent_term.put(
          __MODULE__,
          Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false)
        )

        secret()

      secret ->
        secret
    end
  end

  defp format(ip), do: ip |> :inet.ntoa() |> to_string()

  defp parse(cidrs) do
    Enum.map(cidrs, fn cidr ->
      with [address, length] <- String.split(cidr, "/"),
           {:ok, ip} <- :inet.parse_strict_address(String.to_charlist(address)),
           {length, ""} when length >= 0 <- Integer.parse(length),
           true <- length <= tuple_size(ip) * width(ip) do
        {ip, length}
      else
        _ -> raise ArgumentError, "not an address range: #{inspect(cidr)}"
      end
    end)
  end

  defp parse_address(value) do
    case value |> String.trim() |> String.to_charlist() |> :inet.parse_strict_address() do
      {:ok, ip} -> {:ok, unmap(ip)}
      {:error, _} -> :error
    end
  end

  # A server listening on IPv6 sees IPv4 connections as ::ffff:a.b.c.d.
  defp unmap({0, 0, 0, 0, 0, 0xFFFF, high, low}),
    do: {high >>> 8, high &&& 0xFF, low >>> 8, low &&& 0xFF}

  defp unmap(ip), do: ip

  defp within?(ip, ranges) do
    ip = unmap(ip)

    Enum.any?(ranges, fn {network, length} ->
      tuple_size(network) == tuple_size(ip) and prefix(ip, length) == prefix(network, length)
    end)
  end

  defp width(ip), do: if(tuple_size(ip) == 4, do: 8, else: 16)

  defp prefix(ip, length) do
    width = width(ip)

    number =
      ip |> Tuple.to_list() |> Enum.reduce(0, fn part, acc -> (acc <<< width) + part end)

    number >>> (tuple_size(ip) * width - length)
  end
end
