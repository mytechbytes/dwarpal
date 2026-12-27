defmodule HostAppWeb.DwarpalRouterTest do
  use ExUnit.Case, async: true

  # An app with no workspaces: it needs neither `Dwarpal.Workspaces.Plugs` nor
  # any workspace screen.
  defmodule IdentityOnlyRouter do
    use HostAppWeb, :router

    import Dwarpal.Auth
    import Dwarpal.Web.Router

    pipeline :browser do
      plug(:accepts, ["html"])
      plug(:fetch_session)
      plug(:fetch_live_flash)
      plug(:protect_from_forgery)
      plug(:fetch_current_scope_for_user)
      plug(Dwarpal.Locale)
    end

    pipeline :api do
      plug(:accepts, ["json"])
    end

    pipeline :api_authenticated do
      plug(:fetch_api_token)
      plug(:require_authenticated_api)
    end

    dwarpal_routes(:none)
  end

  defmodule PersonalRouter do
    use HostAppWeb, :router

    import Dwarpal.Auth
    import Dwarpal.Web.Router

    pipeline :browser do
      plug(:accepts, ["html"])
      plug(:fetch_session)
      plug(:fetch_live_flash)
      plug(:protect_from_forgery)
      plug(:fetch_current_scope_for_user)
      plug(Dwarpal.Locale)
    end

    pipeline :api do
      plug(:accepts, ["json"])
    end

    pipeline :api_authenticated do
      plug(:fetch_api_token)
      plug(:require_authenticated_api)
    end

    dwarpal_routes(:personal)
  end

  defp paths(router), do: router.__routes__() |> Enum.map(& &1.path) |> MapSet.new()

  test "the full router has the account, workspace and invitation routes" do
    paths = paths(HostAppWeb.Router)

    for path <- ~w(/users/log-in /users/settings /users/sessions /auth/:provider
                   /workspaces /workspaces/new /w/:slug /w/:slug/members
                   /invitations/:token) do
      assert path in paths, "missing #{path}"
    end
  end

  test "tenancy none keeps sign-in and the account and drops the workspaces" do
    paths = paths(IdentityOnlyRouter)

    for path <- ~w(/users/register /users/log-in /users/log-in/:token /users/reset-password
                   /users/settings /users/settings/api-tokens /users/sessions /users/confirm
                   /users/log-out /auth/:provider /auth/:provider/callback
                   /api/tokens /api/tokens/refresh /api/me) do
      assert path in paths, "missing #{path}"
    end

    refute Enum.any?(paths, &String.starts_with?(&1, "/w/"))
    refute Enum.any?(paths, &String.starts_with?(&1, "/workspaces"))
    refute Enum.any?(paths, &String.starts_with?(&1, "/invitations"))
  end

  test "tenancy personal has the same routes as none: no workspace screens" do
    assert paths(PersonalRouter) == paths(IdentityOnlyRouter)
  end

  test "dwarpal_routes() with no argument is the same as workspaces" do
    assert paths(HostAppWeb.Router) |> MapSet.member?("/w/:slug/apps")
  end

  describe "screens of your own" do
    test "a named screen is served in place of the package's" do
      defmodule OwnScreenRouter do
        use HostAppWeb, :router

        import Dwarpal.Auth
        import Dwarpal.Workspaces.Plugs
        import Dwarpal.Web.Router

        pipeline :browser do
          plug(:accepts, ["html"])
        end

        pipeline :api do
          plug(:accepts, ["json"])
        end

        pipeline :api_authenticated do
          plug(:fetch_api_token)
        end

        dwarpal_routes(screens: [workspace_members: HostAppWeb.ReportLive.Index])
      end

      info = Phoenix.Router.route_info(OwnScreenRouter, "GET", "/w/acme/members", "localhost")
      assert {HostAppWeb.ReportLive.Index, :index, _, _} = info.phoenix_live_view
    end

    test "a name that is no screen is an error" do
      assert_raise ArgumentError, ~r/no screens \[:members\]/, fn ->
        Code.eval_quoted(
          quote do
            defmodule HostAppWeb.DwarpalRouterTest.UnknownScreenRouter do
              use HostAppWeb, :router
              import Dwarpal.Web.Router

              dwarpal_routes(screens: [members: HostAppWeb.ReportLive.Index])
            end
          end
        )
      end
    end
  end
end
