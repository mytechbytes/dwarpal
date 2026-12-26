defmodule Dwarpal.Webhooks.Address do
  @moduledoc false
  # WH-04: which addresses a webhook may be sent to. Only public ones.

  import Bitwise

  @doc false
  # The address to connect to: every address the name has must be public.
  def resolve(host) do
    name = host |> String.downcase() |> String.trim_trailing(".")

    cond do
      name == "localhost" or String.ends_with?(name, [".localhost", ".local", ".internal"]) ->
        :error

      true ->
        case lookup(name) do
          [ip | _] = ips -> if Enum.all?(ips, &public?/1), do: {:ok, ip}, else: :error
          [] -> :error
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

  @doc false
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
