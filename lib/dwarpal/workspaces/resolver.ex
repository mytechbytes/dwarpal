defmodule Dwarpal.Workspaces.Resolver do
  @moduledoc """
  Finds out which workspace a request is for.

  A resolver looks at the request and the signed-in user and answers with a
  workspace **slug**. Dwarpal then loads that workspace with
  `Dwarpal.Workspaces.load_scope/2`, which checks that the user belongs to it,
  so a resolver can never give anyone access to a workspace: the worst it can
  do is name one they cannot enter (a 404).

  Three are built in:

    * `Dwarpal.Workspaces.Resolver.Slug` reads the slug from the URL
      (`/w/:slug`). It is the default.
    * `Dwarpal.Workspaces.Resolver.Personal` gives each user their own
      workspace, with nothing in the URL. It is the default when
      `tenancy: :personal`.
    * `Dwarpal.Workspaces.Resolver.CustomDomain` maps the request's host to the
      workspace that has verified it (WS-06), and answers `:none` for any other
      host — so you chain it ahead of another resolver (usually `Slug`) that
      handles your primary host. Its own docs show the chaining resolver.

  Choose one for the whole app with `config :dwarpal, workspace: [resolver: Mod]`,
  or for one scope of routes:

      pipeline :team do
        plug :fetch_current_workspace, resolver: MyApp.TeamResolver
      end

  and in a LiveView session
  `{Dwarpal.Auth.LiveHooks, {:require_workspace, resolver: MyApp.TeamResolver}}`.

  ## Writing one

      defmodule MyApp.TeamResolver do
        @behaviour Dwarpal.Workspaces.Resolver

        @impl true
        def resolve(%{host: host}, _user), do: {:ok, host |> String.split(".") |> hd()}
      end

  The request is a map with `:params` (the route's path parameters, or the
  LiveView's mount parameters), `:host` and `:path` (`nil` when the request is a
  LiveView mount, which has no path yet).
  """

  alias Dwarpal.Tenancy

  @type request :: %{params: map(), host: String.t() | nil, path: String.t() | nil}

  @doc "The slug of the request's workspace, or `:none`."
  @callback resolve(request(), user :: struct()) :: {:ok, String.t()} | :none

  @doc """
  The path to a workspace's page, for `Dwarpal.Workspaces.path/2`. Without it
  the path is `<path_prefix>/<slug><rest>`.
  """
  @callback path(workspace_or_slug :: struct() | String.t(), rest :: String.t()) :: String.t()

  @doc """
  The scheme and host a workspace is served on, such as
  `"https://acme.myapp.com"`, with no trailing slash. Define it when a
  workspace's pages live on a host of their own, so that links from elsewhere
  reach it. Without it every workspace is on the endpoint's `url/0`.
  """
  @callback origin(workspace_or_slug :: struct() | String.t()) :: String.t()

  @optional_callbacks path: 2, origin: 1

  @doc "The resolver's `origin/1` for the workspace, or `nil` when it has none."
  @spec origin(module(), struct() | String.t()) :: String.t() | nil
  def origin(resolver, workspace_or_slug) do
    Code.ensure_loaded(resolver)

    if function_exported?(resolver, :origin, 1),
      do: resolver.origin(workspace_or_slug)
  end

  @doc """
  The resolver in use: the `:resolver` option if given, else
  `workspace: [resolver: ...]` in config, else the one the tenancy mode implies.
  """
  @spec current(keyword()) :: module()
  def current(opts \\ []) do
    opts[:resolver] || Dwarpal.Config.get([:workspace, :resolver]) || dedicated() ||
      default(Tenancy.current())
  end

  defp dedicated do
    case Dwarpal.Config.get([:workspace, :dedicated]) do
      slug when is_binary(slug) and slug != "" -> Dwarpal.Workspaces.Resolver.Dedicated
      _ -> nil
    end
  end

  defp default(:personal), do: Dwarpal.Workspaces.Resolver.Personal
  defp default(_mode), do: Dwarpal.Workspaces.Resolver.Slug

  @doc "Asks `resolver` for the request's workspace slug."
  @spec resolve(module(), request(), struct()) :: {:ok, String.t()} | :none
  def resolve(resolver, request, user) do
    case resolver.resolve(request, user) do
      {:ok, slug} when is_binary(slug) and slug != "" -> {:ok, slug}
      _ -> :none
    end
  end

  @doc "The path to a workspace with `resolver`, falling back to the slug path."
  @spec path(module(), struct() | String.t(), String.t()) :: String.t()
  def path(resolver, workspace_or_slug, rest) do
    Code.ensure_loaded(resolver)

    if function_exported?(resolver, :path, 2) do
      resolver.path(workspace_or_slug, rest)
    else
      Dwarpal.Workspaces.Resolver.Slug.path(workspace_or_slug, rest)
    end
  end
end

defmodule Dwarpal.Workspaces.Resolver.Slug do
  @moduledoc """
  Finds the workspace from the `:slug` path parameter: `/w/:slug/...`, with
  the prefix set by `workspace: [path_prefix: ...]`. The default resolver.
  """
  @behaviour Dwarpal.Workspaces.Resolver

  @impl true
  def resolve(%{params: %{"slug" => slug}}, _user) when is_binary(slug), do: {:ok, slug}
  def resolve(_request, _user), do: :none

  @impl true
  def path(%{slug: slug}, rest), do: path(slug, rest)

  def path(slug, rest) when is_binary(slug),
    do: Dwarpal.Config.get([:workspace, :path_prefix]) <> "/" <> slug <> rest
end

defmodule Dwarpal.Workspaces.Resolver.Personal do
  @moduledoc """
  Gives every signed-in user their own workspace, with nothing in the URL. The
  default resolver when `tenancy: :personal`.

  The workspace is created the first time it is needed, so a user who signed up
  before the app switched to personal workspaces gets theirs on their next
  request. Only a user whose email is verified has one: for anyone else the
  request is a 404, as creating a workspace needs a verified email.

  Paths have no workspace in them: `Dwarpal.Workspaces.path(workspace, "/notes")`
  is `"/notes"`.
  """
  @behaviour Dwarpal.Workspaces.Resolver

  @impl true
  def resolve(_request, user) do
    case Dwarpal.Workspaces.ensure_personal_workspace(user) do
      {:ok, workspace} -> {:ok, workspace.slug}
      _ -> :none
    end
  end

  @impl true
  def path(_workspace, ""), do: "/"
  def path(_workspace, rest), do: rest
end

defmodule Dwarpal.Workspaces.Resolver.CustomDomain do
  @moduledoc """
  Finds the workspace from the request's **host**: the workspace that has claimed
  and verified that hostname (WS-06). Answers `:none` for any host no workspace
  has verified, and whenever custom domains are switched off
  (`custom_domains.enabled`).

  Because it answers `:none` for unknown hosts, it does not stand alone — your
  primary host (where `/w/:slug` lives) needs another resolver. Chain them in a
  tiny resolver of your own, custom host first:

      defmodule MyAppWeb.WorkspaceResolver do
        @behaviour Dwarpal.Workspaces.Resolver
        alias Dwarpal.Workspaces.Resolver.{CustomDomain, Slug}

        @impl true
        def resolve(request, user) do
          case CustomDomain.resolve(request, user) do
            {:ok, slug} -> {:ok, slug}
            :none -> Slug.resolve(request, user)
          end
        end

        @impl true
        def path(workspace, rest), do: Slug.path(workspace, rest)
      end

  On a verified custom host the workspace is served at the root, so links are
  host-relative: `Dwarpal.Workspaces.path(workspace, "/members")` is `"/members"`.
  Membership is still checked when the scope loads, so mapping a host to a
  workspace never grants access on its own.
  """
  @behaviour Dwarpal.Workspaces.Resolver

  @impl true
  def resolve(%{host: host}, _user), do: Dwarpal.Workspaces.CustomDomains.resolve_host(host)
  def resolve(_request, _user), do: :none

  @impl true
  def path(_workspace, ""), do: "/"
  def path(_workspace, rest), do: rest
end

defmodule Dwarpal.Workspaces.Resolver.Subdomain do
  @moduledoc """
  Finds the workspace from the leftmost label of the request's **host** (WS-05):
  under a base domain of `"app.com"`, `acme.app.com` is the `"acme"` workspace.

  Configure it (both keys live under `:workspace`):

      config :dwarpal,
        workspace: [
          resolver: Dwarpal.Workspaces.Resolver.Subdomain,
          subdomain: [base: "app.com", reserved: ["www"]]
        ]

  It answers `:none` — a 404 inside a workspace scope — for the base domain
  itself (`app.com`), a reserved subdomain (`www.app.com`), a host that is not
  under the base domain, and a deeper host whose label would contain a dot
  (`a.b.app.com`). Keep your marketing and root pages on the base domain, in a
  scope that does not run `fetch_current_workspace`. With no `base` set it always
  answers `:none`.

  The workspace is served at the root of its subdomain, so links are
  host-relative: `Dwarpal.Workspaces.path(workspace, "/members")` is
  `"/members"`, and the dashboard is `workspace: [dashboard_path: ...]`. To link
  to a *different* workspace use `Dwarpal.Workspaces.link/2`, which has its host,
  taking the scheme and port from the endpoint's `url/0`. Membership is still
  checked when the scope loads, so mapping a host to a workspace never grants
  access on its own.
  """
  @behaviour Dwarpal.Workspaces.Resolver

  @impl true
  def resolve(%{host: host}, _user) when is_binary(host) do
    label(host, base(), reserved())
  end

  def resolve(_request, _user), do: :none

  @impl true
  def path(_workspace, ""), do: Dwarpal.Config.get([:workspace, :dashboard_path])
  def path(_workspace, rest), do: rest

  @impl true
  def origin(%{slug: slug}), do: origin(slug)

  def origin(slug) when is_binary(slug), do: origin_for(slug <> "." <> base())

  # A host's address, with the scheme and port the app is served on.
  @doc false
  def origin_for(host) do
    uri = URI.parse(Dwarpal.Config.get(:endpoint).url())
    URI.to_string(%URI{scheme: uri.scheme, host: host, port: uri.port})
  end

  defp base, do: Dwarpal.Config.get([:workspace, :subdomain, :base])
  defp reserved, do: Dwarpal.Config.get([:workspace, :subdomain, :reserved]) || []

  defp label(_host, base, _reserved) when base in [nil, ""], do: :none

  defp label(host, base, reserved) do
    host = String.downcase(host)
    base = String.downcase(base)
    suffix = "." <> base

    with true <- String.ends_with?(host, suffix),
         prefix = String.replace_suffix(host, suffix, ""),
         true <- prefix != "" and not String.contains?(prefix, ".") and prefix not in reserved do
      {:ok, prefix}
    else
      _ -> :none
    end
  end
end

defmodule Dwarpal.Workspaces.Resolver.Hosts do
  @moduledoc """
  `Dwarpal.Workspaces.Resolver.Subdomain`, plus each workspace's own verified
  domain (`Dwarpal.Workspaces.CustomDomains`):

      config :dwarpal,
        workspace: [
          resolver: Dwarpal.Workspaces.Resolver.Hosts,
          dashboard_path: "/dashboard",
          subdomain: [base: "app.com", reserved: ["www"]]
        ]

  A host at or under the base domain is read as a subdomain only, so a claimed
  domain can never take over one of the app's own hosts. Any other host is looked
  up among the verified custom domains. Links to a workspace use its domain when
  one is live (`Dwarpal.Workspaces.CustomDomains.mark_live/1`; the first verified,
  if several), and its subdomain otherwise.

  Sessions are not shared between domains: a person signed in on the base domain
  is not signed in on a workspace's own domain.
  """
  @behaviour Dwarpal.Workspaces.Resolver

  alias Dwarpal.Workspaces.CustomDomains
  alias Dwarpal.Workspaces.Resolver.Subdomain

  @impl true
  def resolve(%{host: host} = request, user) when is_binary(host) do
    if CustomDomains.own_host?(host),
      do: Subdomain.resolve(request, user),
      else: CustomDomains.resolve_host(host)
  end

  def resolve(_request, _user), do: :none

  @impl true
  def path(workspace, rest), do: Subdomain.path(workspace, rest)

  @impl true
  def origin(workspace_or_slug) do
    case CustomDomains.primary_host(workspace_or_slug) do
      nil -> Subdomain.origin(workspace_or_slug)
      host -> Subdomain.origin_for(host)
    end
  end
end

defmodule Dwarpal.Workspaces.Resolver.Dedicated do
  @moduledoc """
  Dedicated-instance mode (WS-15): the whole deployment serves one workspace, so
  every request resolves to the slug in `workspace: [dedicated: ...]`, whatever
  the URL or host says. The same code and the existing `/w/:slug` routes run
  unchanged — config alone makes the instance single-tenant. Answers `:none`
  when `dedicated` is not set.

  It defines no `path/2`, so links keep the usual slug paths
  (`Dwarpal.Workspaces.path(workspace, "/members")` is `"/w/acme/members"`) and
  nothing in the router has to change. The workspace switcher and "create
  workspace" are hidden by `Dwarpal.Workspaces.dedicated?/0`. Membership is still
  checked when the scope loads, so pinning the instance to a workspace grants no
  access on its own: provision members by invitation or email-domain auto-join.

  Set `resolver:` explicitly if you want a different path scheme (for example,
  serving the workspace at the root of the host).
  """
  @behaviour Dwarpal.Workspaces.Resolver

  @impl true
  def resolve(_request, _user) do
    case Dwarpal.Config.get([:workspace, :dedicated]) do
      slug when is_binary(slug) and slug != "" -> {:ok, slug}
      _ -> :none
    end
  end
end
