defmodule Dwarpal.Sso.HTTPAdapter do
  @moduledoc false
  # A workspace admin chooses the identity provider, so every request made to
  # it (discovery, keys, token, user info) goes to a public https address only.

  @behaviour Assent.HTTPAdapter

  alias Dwarpal.Webhooks.Address

  @impl true
  def request(method, url, body, headers, opts) do
    opts = opts || []

    if allow_private?() do
      Assent.HTTPAdapter.Req.request(method, url, body, headers, opts)
    else
      with %URI{scheme: "https", host: host} = uri when is_binary(host) <- URI.parse(url),
           {:ok, ip} <- Address.resolve(host) do
        # Connect to the address just checked; the name is still used for TLS.
        inet6 = if tuple_size(ip) == 8, do: [transport_opts: [inet6: true]], else: []
        pinned = URI.to_string(%{uri | host: ip |> :inet.ntoa() |> to_string(), authority: nil})
        opts = Keyword.put(opts, :connect_options, [hostname: host] ++ inet6)

        Assent.HTTPAdapter.Req.request(method, pinned, body, headers, opts)
      else
        _ -> {:error, :address_not_allowed}
      end
    end
  end

  @doc false
  # Whether a URL may be configured or sent to a browser. A name that does not
  # resolve is let through here; `request/5` still refuses to call it.
  def acceptable?(url) do
    allow_private?() or
      case URI.parse(url) do
        %URI{scheme: "https", host: host} when is_binary(host) and host != "" ->
          Address.check(host) != :private

        _ ->
          false
      end
  end

  defp allow_private?, do: Dwarpal.Config.get([:sso, :allow_private_addresses]) == true
end
