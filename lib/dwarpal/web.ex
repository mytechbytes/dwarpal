defmodule Dwarpal.Web do
  @moduledoc """
  The component set Dwarpal's screens are built from, served by the package, so
  an update changes them without copying files.

  In your web module's `html_helpers`:

      use Dwarpal.Web

  It imports `Dwarpal.Web.CoreComponents`, `Dwarpal.Web.UIComponents` and
  `Dwarpal.Components`. To replace one with your own, leave it out of the
  import and define or import yours:

      use Dwarpal.Web, except: [button: 1]

  Colours, radii and fonts come from your `assets/css/theme.css`. Two lines in
  your assets let Tailwind see the classes and LiveView find the hooks:

      /* app.css */
      @source "../../deps/dwarpal/lib/dwarpal/web";

      // app.js
      import {hooks as dwarpalHooks} from "phoenix-colocated/dwarpal"
      // new LiveSocket(..., {hooks: {...colocatedHooks, ...dwarpalHooks}})

  If your app copied the components with `mix dwarpal.gen.ui`, it keeps using
  its copies and needs none of this.
  """

  @modules [Dwarpal.Web.CoreComponents, Dwarpal.Web.UIComponents, Dwarpal.Components]

  # `use Dwarpal.Web, :live_view` and the like are what the package's own
  # screens start from.
  @doc false
  defmacro __using__(:live_view) do
    quote do
      use Phoenix.LiveView
      on_mount({Dwarpal.Web.AppHooks, :clear_stale_errors})
      on_mount(Dwarpal.Web.AppHooks)
      unquote(screen_helpers())
    end
  end

  defmacro __using__(:live_component) do
    quote do
      use Phoenix.LiveComponent
      unquote(screen_helpers())
    end
  end

  defmacro __using__(:html) do
    quote do
      use Phoenix.Component

      import Phoenix.Controller,
        only: [get_csrf_token: 0, view_module: 1, view_template: 1]

      unquote(screen_helpers())
    end
  end

  defmacro __using__(:controller) do
    quote do
      use Phoenix.Controller, formats: [:html, :json]

      import Plug.Conn
      import Dwarpal.Web.Paths
      import Dwarpal.Web.Translate, only: [gettext: 1, gettext: 2, ngettext: 3, ngettext: 4]
    end
  end

  defmacro __using__(opts) do
    except = Keyword.get(opts, :except, [])

    for module <- @modules do
      Code.ensure_compiled!(module)

      own =
        for {name, arity} <- except, function_exported?(module, name, arity), do: {name, arity}

      quote do
        import unquote(module), except: unquote(own)
      end
    end
  end

  @doc false
  # What the screens call the app when it has not set `site: [name:]`.
  def default_name do
    Dwarpal.Config.get(:endpoint)
    |> Module.split()
    |> hd()
    |> String.replace_suffix("Web", "")
  end

  defp screen_helpers do
    quote do
      import Dwarpal.Web.Translate, only: [gettext: 1, gettext: 2, ngettext: 3, ngettext: 4]
      import Dwarpal.Web.Paths
      import Phoenix.HTML
      use Dwarpal.Web
      alias Phoenix.LiveView.JS
      alias Dwarpal.Web.Frame, as: Layouts
    end
  end
end
