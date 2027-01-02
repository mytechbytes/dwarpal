defmodule Dwarpal.Email.HTML do
  @moduledoc false
  # The HTML part made from a message's text, for templates that give none:
  # a card with the logo or name, the paragraphs, and the link as a button.
  # Styles are inline, as mail programs ask.

  use Gettext, backend: Dwarpal.Gettext

  def render(subject, text, assigns) do
    Dwarpal.Locale.with_locale(assigns[:locale], fn -> page(subject, text, assigns) end)
  end

  defp page(subject, text, assigns) do
    color = Dwarpal.Brand.primary_or_default()
    url = assigns[:url]

    """
    <!DOCTYPE html>
    <html lang="#{escape(Gettext.get_locale(Dwarpal.Gettext))}">
    <head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
    <title>#{escape(subject)}</title></head>
    <body style="margin:0;padding:24px;background:#f5f7f6;color:#14201c;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Arial,sans-serif;font-size:15px;line-height:1.6">
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:520px;margin:0 auto">
    <tr><td style="padding:0 0 16px">#{header()}</td></tr>
    <tr><td style="background:#ffffff;border:1px solid #e2e7e5;border-top:4px solid #{color};border-radius:12px;padding:28px">
    #{paragraphs(text, url, color)}
    </td></tr>
    #{footer()}#{social(assigns[:social_links] || Dwarpal.SocialLinks.get())}
    </table>
    </body>
    </html>
    """
  end

  defp header do
    name = name()

    case Dwarpal.Brand.logo_url() do
      nil ->
        ~s(<span style="font-size:18px;font-weight:700">#{escape(name)}</span>)

      logo ->
        ~s(<img src="#{escape(logo)}" alt="#{escape(name)}" height="36" style="height:36px">)
    end
  end

  defp footer do
    case Dwarpal.Config.get([:site, :support_email]) do
      nil ->
        ""

      email ->
        ~s(<tr><td style="padding:16px 4px 0;font-size:13px;color:#46534f">) <>
          ~s(<a href="mailto:#{escape(email)}" style="color:#46534f">#{escape(email)}</a></td></tr>)
    end
  end

  defp social([]), do: ""

  defp social(links) do
    anchors =
      Enum.map_join(links, " &middot; ", fn link ->
        ~s(<a href="#{escape(link.url)}" style="color:#46534f">#{escape(link.label)}</a>)
      end)

    ~s(<tr><td style="padding:12px 4px 0;font-size:13px;color:#46534f">#{anchors}</td></tr>)
  end

  defp name do
    case Dwarpal.Config.get([:site, :name]) || Dwarpal.Config.get([:email, :from]) do
      {name, _address} -> name
      name -> to_string(name)
    end
  end

  defp paragraphs(text, url, color) do
    text
    |> String.split(~r/\n\s*\n/, trim: true)
    |> Enum.map_join("\n", &paragraph(&1, url, color))
  end

  defp paragraph(block, url, color) do
    if url && String.trim(block) == url do
      button(url, color)
    else
      lines = block |> String.trim() |> String.split("\n") |> Enum.map_join("<br>", &escape/1)
      ~s(<p style="margin:0 0 16px">#{lines}</p>)
    end
  end

  # The address is written out too, for a program that does not follow buttons.
  defp button(url, color) do
    href = escape(url)

    """
    <p style="margin:24px 0"><a href="#{href}" style="display:inline-block;background:#{color};color:#{Dwarpal.Brand.text_on(color)};text-decoration:none;font-weight:600;padding:12px 24px;border-radius:8px">#{escape(dgettext("emails", "Open the link"))}</a></p>
    <p style="margin:0 0 16px;font-size:13px;color:#46534f;word-break:break-all">#{href}</p>
    """
  end

  defp escape(value),
    do: value |> to_string() |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
