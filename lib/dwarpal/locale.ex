defmodule Dwarpal.Locale do
  @moduledoc """
  Picks the language of a request or an email (UI-06).

  Users store a locale such as `"hi-IN"` (`profile.locales` lists the choices).
  Gettext works on the language part, `"hi"`. The order of preference is:

    1. the signed-in user's saved locale;
    2. the browser's `Accept-Language` header;
    3. `profile.default_locale`.

  Only a language Dwarpal's config lists (`profile.locales`) is used.

  Put the plug in your browser pipeline, after `fetch_current_scope_for_user`,
  and the hook in your `live_session`, so pages and LiveViews follow it:

      plug Dwarpal.Locale

      live_session :app, on_mount: [{Dwarpal.Auth.LiveHooks, :set_locale}, ...]

  It sets the process locale for every Gettext backend (`Gettext.put_locale/1`).
  """

  import Plug.Conn

  @behaviour Plug

  @session_key "dwarpal_locale"

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    scope = conn.assigns[:current_scope]
    user = scope && scope.user

    locale = resolve(user, header(conn))
    set(locale)

    # Kept in the session, so a LiveView, which cannot see the header, uses
    # the same language when it connects.
    conn
    |> assign(:locale, locale)
    |> put_session(@session_key, locale)
  end

  @doc """
  The locale for a LiveView: the user's saved one, else the one the plug kept
  in the session, else the default. Used by the `:set_locale` hook.
  """
  @spec from_session(map() | nil, map()) :: String.t()
  def from_session(user, session) do
    allowed = Dwarpal.Config.get([:profile, :locales])
    saved = user && Map.get(user, :locale)
    kept = session[@session_key]

    cond do
      saved in allowed -> saved
      kept in allowed -> kept
      true -> Dwarpal.Config.get([:profile, :default_locale])
    end
  end

  @doc """
  The locale to use: the user's saved one if allowed, else the first allowed
  match in an `Accept-Language` header, else the default.
  """
  @spec resolve(map() | nil, String.t() | nil) :: String.t()
  def resolve(user, accept_language \\ nil) do
    allowed = Dwarpal.Config.get([:profile, :locales])

    saved = user && Map.get(user, :locale)

    cond do
      saved in allowed -> saved
      match = match_header(accept_language, allowed) -> match
      true -> Dwarpal.Config.get([:profile, :default_locale])
    end
  end

  @doc "Sets the Gettext locale of this process from a locale such as `\"hi-IN\"`."
  @spec set(String.t()) :: String.t()
  def set(locale) do
    Gettext.put_locale(language(locale))
    locale
  end

  @doc """
  Runs `fun` with the Gettext locale of `locale` and puts the old one back.
  A `nil` locale uses `profile.default_locale`.
  """
  @spec with_locale(String.t() | nil, (-> result)) :: result when result: term()
  def with_locale(locale, fun) do
    locale = locale || Dwarpal.Config.get([:profile, :default_locale])
    Gettext.with_locale(language(locale), fun)
  end

  @doc "The language part of a locale: `\"hi-IN\"` gives `\"hi\"`."
  @spec language(String.t()) :: String.t()
  def language(locale), do: locale |> String.split(["-", "_"]) |> hd() |> String.downcase()

  defp header(conn), do: conn |> get_req_header("accept-language") |> List.first()

  defp match_header(nil, _allowed), do: nil

  defp match_header(header, allowed) do
    header
    |> String.split(",")
    |> Enum.map(&parse_range/1)
    |> Enum.sort_by(fn {_tag, q} -> -q end)
    |> Enum.find_value(fn {tag, _q} -> find_allowed(tag, allowed) end)
  end

  defp parse_range(range) do
    [tag | params] = range |> String.trim() |> String.split(";")

    q =
      Enum.find_value(params, 1.0, fn param ->
        with "q=" <> value <- String.trim(param),
             {q, ""} <- Float.parse(value) do
          q
        else
          _ -> nil
        end
      end)

    {String.trim(tag), q}
  end

  # An exact match first ("hi-IN"), then any allowed locale of that language.
  defp find_allowed("*", _allowed), do: nil

  defp find_allowed(tag, allowed) do
    Enum.find(allowed, &(String.downcase(&1) == String.downcase(tag))) ||
      Enum.find(allowed, &(language(&1) == language(tag)))
  end
end
