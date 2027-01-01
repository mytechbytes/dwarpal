defmodule Dwarpal.Workspaces.LegacyPaths do
  @moduledoc """
  Sends the old `/w/:slug/...` addresses of an app that moved its workspaces to
  hosts of their own, so bookmarks and emailed links keep working.

  Put it in the endpoint, before the router, which no longer knows these paths:

      plug Dwarpal.Workspaces.LegacyPaths
      plug MyAppWeb.Router

  It does nothing unless the resolver has an `origin/1`. Redirects are temporary
  (302, or 307 to keep the method and body of a write) until `permanent: true`
  makes them 301 and 308, which browsers remember.
  """
  @behaviour Plug

  import Plug.Conn

  alias Dwarpal.Workspaces
  alias Dwarpal.Workspaces.Resolver

  @impl true
  def init(options), do: Keyword.get(options, :permanent, false)

  @impl true
  def call(conn, permanent?) do
    prefix = String.split(Dwarpal.Config.get([:workspace, :path_prefix]), "/", trim: true)

    with {^prefix, [slug | rest]} <- Enum.split(conn.path_info, length(prefix)),
         # A slug is one DNS label; anything else would name another host.
         true <- Regex.match?(~r/\A[a-z0-9-]+\z/, slug),
         resolver = Resolver.current(),
         origin when is_binary(origin) <- Resolver.origin(resolver, slug) do
      path =
        if rest == [],
          do: Workspaces.path(slug),
          else: "/" <> Enum.join(rest, "/")

      query = if conn.query_string == "", do: "", else: "?" <> conn.query_string

      conn
      |> put_resp_header("location", origin <> path <> query)
      |> send_resp(status(conn.method, permanent?), "")
      |> halt()
    else
      _ -> conn
    end
  end

  defp status(method, permanent?) when method in ["GET", "HEAD"],
    do: if(permanent?, do: 301, else: 302)

  defp status(_method, permanent?), do: if(permanent?, do: 308, else: 307)
end
