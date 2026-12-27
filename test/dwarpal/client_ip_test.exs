defmodule Dwarpal.Plug.ClientIPTest do
  use ExUnit.Case, async: true

  alias Dwarpal.Plug.ClientIP

  @visitor {203, 0, 113, 7}
  @cloudflare {104, 16, 0, 1}
  @proxy {10, 0, 0, 2}
  @stranger {198, 51, 100, 9}

  defp resolve(opts, peer, headers) do
    conn = %{Plug.Test.conn(:get, "/") | remote_ip: peer}

    headers
    |> Enum.reduce(conn, fn {name, value}, conn ->
      Plug.Conn.put_req_header(conn, name, value)
    end)
    |> ClientIP.call(ClientIP.init(opts))
  end

  defp ip(opts, peer, headers), do: resolve(opts, peer, headers).remote_ip

  test "forwarded headers count only from a trusted peer" do
    headers = [{"x-forwarded-for", "203.0.113.7"}]

    assert ip([], @proxy, headers) == @visitor
    assert ip([], @stranger, headers) == @stranger
  end

  test "only the last entry is read" do
    assert ip([], @proxy, [{"x-forwarded-for", "1.2.3.4, 203.0.113.7"}]) == @visitor
    assert ip([], @proxy, [{"x-forwarded-for", "203.0.113.7, nonsense"}]) == @proxy
  end

  test "the header is believed only when the hop is the service that sets it" do
    opts = [trusted: [:private, :cloudflare], header: "cf-connecting-ip"]
    claim = {"cf-connecting-ip", "203.0.113.7"}

    assert ip(opts, @proxy, [{"x-forwarded-for", "104.16.0.1"}, claim]) == @visitor
    assert ip(opts, @cloudflare, [claim]) == @visitor
    assert ip(opts, @proxy, [{"x-forwarded-for", "198.51.100.9"}, claim]) == @stranger
    assert ip(opts, @proxy, [claim]) == @proxy
    assert ip(opts, @stranger, [claim]) == @stranger
  end

  test "with no service named, the header comes from your own proxy" do
    opts = [header: "x-real-ip"]

    assert ip(opts, @proxy, [{"x-real-ip", "203.0.113.7"}]) == @visitor
    assert ip(opts, @stranger, [{"x-real-ip", "203.0.113.7"}]) == @stranger
  end

  test "IPv4 addresses carried in IPv6 are judged as IPv4" do
    mapped = {0, 0, 0, 0, 0, 0xFFFF, 0x0A00, 0x0002}

    assert ip([], mapped, [{"x-forwarded-for", "203.0.113.7"}]) == @visitor
  end

  test "a socket is told the address, and a client cannot forge it" do
    conn = resolve([], @proxy, [{"x-forwarded-for", "203.0.113.7"}])

    assert ClientIP.from_headers(conn.req_headers) == @visitor
    assert ClientIP.from_headers([{"x-client-ip", "guess 1.2.3.4"}]) == nil
    assert ClientIP.from_headers([{"x-client-ip", "1.2.3.4"}]) == nil

    replaced = resolve([], @stranger, [{"x-client-ip", "1.2.3.4"}])
    assert ClientIP.from_headers(replaced.req_headers) == @stranger
  end

  test "a range that makes no sense is refused" do
    assert_raise ArgumentError, fn -> ClientIP.init(trusted: ["10.0.0.0/99"]) end
  end
end
