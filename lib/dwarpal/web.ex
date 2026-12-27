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

  @doc false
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
end
