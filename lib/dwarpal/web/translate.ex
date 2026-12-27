defmodule Dwarpal.Web.Translate do
  @moduledoc """
  The words of the components Dwarpal ships (`Dwarpal.Web`). English and Hindi
  come with the package, in the `ui` domain.

  For another language, or your own wording, name your Gettext backend and put
  the messages in its `ui.po`:

      config :dwarpal, web: [gettext: MyAppWeb.Gettext]

  The same backend translates form errors (its `errors` domain).
  """

  @doc "The backend that translates the components: yours, else Dwarpal's."
  def backend, do: Dwarpal.Config.get([:web, :gettext]) || Dwarpal.Gettext

  # Your backend's words where it has them, and Dwarpal's where it does not.

  @doc false
  def translate(msgid, bindings) do
    backend = backend()
    locale = Gettext.get_locale(backend)

    case backend.lgettext(locale, "ui", nil, msgid, Map.new(bindings)) do
      {:ok, text} ->
        text

      _ ->
        Gettext.with_locale(Dwarpal.Gettext, locale, fn ->
          Gettext.dgettext(Dwarpal.Gettext, "ui", msgid, bindings)
        end)
    end
  end

  @doc false
  def translate_plural(msgid, msgid_plural, count, bindings) do
    backend = backend()
    locale = Gettext.get_locale(backend)
    all = bindings |> Map.new() |> Map.put(:count, count)

    case backend.lngettext(locale, "ui", nil, msgid, msgid_plural, count, all) do
      {:ok, text} ->
        text

      _ ->
        Gettext.with_locale(Dwarpal.Gettext, locale, fn ->
          Gettext.dngettext(Dwarpal.Gettext, "ui", msgid, msgid_plural, count, bindings)
        end)
    end
  end

  # The screens in the package call these as they would an app's Gettext.
  @doc false
  defmacro gettext(msgid, bindings \\ Macro.escape(%{})) do
    quote do
      require Dwarpal.Web.Translate
      Dwarpal.Web.Translate.t(unquote(msgid), unquote(bindings))
    end
  end

  @doc false
  defmacro ngettext(msgid, msgid_plural, count, bindings \\ Macro.escape(%{})) do
    quote do
      require Dwarpal.Web.Translate

      Dwarpal.Web.Translate.tn(
        unquote(msgid),
        unquote(msgid_plural),
        unquote(count),
        unquote(bindings)
      )
    end
  end

  @doc false
  defmacro t(msgid, bindings \\ Macro.escape(%{})) do
    quote do
      require Gettext.Macros

      msgid =
        Gettext.Macros.dgettext_noop_with_backend(Dwarpal.Gettext, "ui", unquote(msgid))

      Dwarpal.Web.Translate.translate(msgid, unquote(bindings))
    end
  end

  @doc false
  defmacro tn(msgid, msgid_plural, count, bindings \\ Macro.escape(%{})) do
    quote do
      require Gettext.Macros

      {msgid, msgid_plural} =
        Gettext.Macros.dngettext_noop_with_backend(
          Dwarpal.Gettext,
          "ui",
          unquote(msgid),
          unquote(msgid_plural)
        )

      Dwarpal.Web.Translate.translate_plural(
        msgid,
        msgid_plural,
        unquote(count),
        unquote(bindings)
      )
    end
  end
end
