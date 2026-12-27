defmodule Dwarpal.Web.ErrorHTML do
  @moduledoc """
  Error pages for 401, 403, 404, 429, 500 and the rest, in your primary brand colour
  and the person's language. Point your endpoint at it:

      config :my_app, MyAppWeb.Endpoint,
        render_errors: [
          formats: [html: Dwarpal.Web.ErrorHTML, json: MyAppWeb.ErrorJSON],
          layout: false
        ]

  `mix dwarpal.install` does this in a new app. The pages carry their own
  styles and read nothing from the database, so they show when other things
  are broken.
  """

  import Dwarpal.Web.Translate, only: [gettext: 1, gettext: 2]

  @doc false
  # Phoenix asks for "404.html" and so on.
  def render(template, assigns) do
    status = template |> String.split(".") |> hd()

    Dwarpal.Locale.with_locale(locale(assigns), fn ->
      {title, message} = words(status, assigns)
      Phoenix.HTML.raw(page(status, title, message))
    end)
  end

  defp locale(%{conn: %{assigns: %{locale: locale}}}), do: locale
  defp locale(_), do: nil

  defp words("401", _), do: {gettext("Sign in needed"), gettext("Sign in to see this page.")}

  # AP-02: an app the workspace has switched off says which.
  defp words("403", %{reason: %Dwarpal.Apps.NotEnabledError{name: name}}) do
    {gettext("Not allowed"),
     gettext(
       "%{name} is not enabled for this workspace. Ask an owner or admin to switch it on.",
       name: name
     )}
  end

  defp words("403", _),
    do: {gettext("Not allowed"), gettext("You do not have access to this page.")}

  defp words("404", _),
    do: {gettext("Page not found"), gettext("The address may be wrong, or the page has moved.")}

  defp words("429", _),
    do: {gettext("Too many requests"), gettext("Wait a little, then try again.")}

  defp words("500", _),
    do:
      {gettext("Something went wrong"),
       gettext("The fault is on our side. Try again in a moment.")}

  defp words(status, _) do
    {Phoenix.Controller.status_message_from_template(status <> ".html"),
     gettext("The page could not be shown.")}
  end

  defp page(status, title, message) do
    color = Dwarpal.Brand.primary_or_default()

    """
    <!DOCTYPE html>
    <html lang="#{escape(Gettext.get_locale(Dwarpal.Gettext))}">
    <head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
    <title>#{escape(title)}</title>
    <style>
    body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;text-align:center;
    background:#f5f7f6;color:#14201c;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,Arial,sans-serif;line-height:1.6}
    main{max-width:26rem;padding:2rem}
    .status{font-size:.875rem;font-weight:700;color:#46534f;letter-spacing:.1em}
    h1{margin:.25rem 0 .5rem;font-size:1.75rem}
    p{margin:0 0 1.5rem;color:#46534f}
    a{display:inline-block;background:#{color};color:#{Dwarpal.Brand.text_on(color)};text-decoration:none;font-weight:600;padding:.7rem 1.4rem;border-radius:.5rem}
    @media (prefers-color-scheme:dark){body{background:#0c1110;color:#e9efed}.status,p{color:#b6c4bf}}
    </style></head>
    <body><main>
    <div class="status">#{escape(status)}</div>
    <h1>#{escape(title)}</h1>
    <p>#{escape(message)}</p>
    <a href="/">#{escape(gettext("Go to the home page"))}</a>
    </main></body>
    </html>
    """
  end

  defp escape(value),
    do: value |> to_string() |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
