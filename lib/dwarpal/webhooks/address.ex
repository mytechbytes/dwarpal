defmodule Dwarpal.Webhooks.Address do
  @moduledoc """
  Is an address one a server may safely call? Only public ones: not this
  machine, not a private or link-local network, not a cloud metadata service.

  Dwarpal checks webhook endpoints and single sign-on providers with it. Use
  `safe_url?/1` before your own code fetches an address a person typed in.

  A name is looked up again when you connect to it, and the answer may have
  changed. To close that gap, connect to the address `resolve/1` returns and
  keep the name for TLS and the `Host` header.
  """

  import Bitwise

  @doc """
  True for an `https` URL whose host resolves to public addresses only.

      Dwarpal.Webhooks.Address.safe_url?("https://example.com/hook")
  """
  @spec safe_url?(String.t()) :: boolean()
  def safe_url?(url) when is_binary(url) do
    case URI.new(url) do
      {:ok, %URI{scheme: "https", host: host}} when is_binary(host) and host != "" ->
        match?({:ok, _}, resolve(host))

      _ ->
        false
    end
  end

  def safe_url?(_), do: false

  @doc """
  The address to connect to for a host name or IP literal. Every address the
  name has must be public, else `:error`.
  """
  @spec resolve(String.t()) :: {:ok, :inet.ip_address()} | :error
  def resolve(host) do
    case check(host) do
      {:ok, ip} -> {:ok, ip}
      _ -> :error
    end
  end

  @doc false
  # Like `resolve/1`, but tells a name that does not resolve from a private one.
  def check(host) do
    name = host |> String.downcase() |> String.trim_trailing(".")

    cond do
      name == "localhost" or String.ends_with?(name, [".localhost", ".local", ".internal"]) ->
        :private

      true ->
        case lookup(name) do
          [ip | _] = ips -> if Enum.all?(ips, &public?/1), do: {:ok, ip}, else: :private
          [] -> :unresolved
        end
    end
  end

  defp lookup(host) do
    charlist = String.to_charlist(host)

    case :inet.parse_address(charlist) do
      {:ok, ip} ->
        [ip]

      {:error, _} ->
        for family <- [:inet, :inet6],
            {:ok, ips} <- [:inet.getaddrs(charlist, family)],
            ip <- ips,
            do: ip
    end
  end

  @doc "True when an IP address tuple is a public one."
  @spec public?(:inet.ip_address()) :: boolean()
  def public?({a, b, c, _d}) do
    not (a in [0, 10, 127] or a >= 224 or (a == 100 and b in 64..127) or
           (a == 169 and b == 254) or (a == 172 and b in 16..31) or (a == 192 and b == 168) or
           (a == 192 and b == 0 and c in [0, 2]) or (a == 198 and b in 18..19) or
           (a == 198 and b == 51 and c == 100) or (a == 203 and b == 0 and c == 113))
  end

  # An IPv4-mapped address is judged as the IPv4 address it carries.
  def public?({0, 0, 0, 0, 0, 0xFFFF, hi, lo}),
    do: public?({hi >>> 8, hi &&& 0xFF, lo >>> 8, lo &&& 0xFF})

  # Otherwise only global unicast (2000::/3), without the ranges that tunnel to
  # IPv4 (Teredo, 6to4) and the documentation range.
  def public?({first, second, _, _, _, _, _, _}) do
    (first &&& 0xE000) == 0x2000 and first != 0x2002 and
      not (first == 0x2001 and second in [0, 0x0DB8])
  end
end
