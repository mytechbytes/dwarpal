defmodule Dwarpal.LocaleTest do
  use ExUnit.Case, async: false

  import Plug.Test
  import Dwarpal.ConfigHelpers

  alias Dwarpal.{Locale, Scope}

  setup do
    put_config(profile: [locales: ["en-IN", "hi-IN"], default_locale: "en-IN"])
    on_exit(fn -> Gettext.put_locale("en") end)
    :ok
  end

  defp call(header, user \\ nil) do
    conn =
      conn(:get, "/")
      |> Plug.Test.init_test_session(%{})
      |> Plug.Conn.assign(:current_scope, user && Scope.new(user: user))

    conn = if header, do: Plug.Conn.put_req_header(conn, "accept-language", header), else: conn
    Locale.call(conn, Locale.init([]))
  end

  describe "resolve/2" do
    test "uses the saved locale of the user first" do
      assert Locale.resolve(%{locale: "hi-IN"}, "en-IN") == "hi-IN"
    end

    test "ignores a saved locale that is no longer allowed" do
      assert Locale.resolve(%{locale: "fr-FR"}, nil) == "en-IN"
    end

    test "falls back to the header, then to the default" do
      assert Locale.resolve(nil, "hi-IN,en;q=0.5") == "hi-IN"
      assert Locale.resolve(nil, "fr-FR") == "en-IN"
      assert Locale.resolve(nil, nil) == "en-IN"
    end

    test "matches a language when the region differs" do
      assert Locale.resolve(nil, "hi") == "hi-IN"
      assert Locale.resolve(nil, "hi-UK") == "hi-IN"
    end

    test "follows the quality weights of the header" do
      assert Locale.resolve(nil, "en-IN;q=0.4, hi-IN;q=0.9") == "hi-IN"
      assert Locale.resolve(nil, "*, hi-IN;q=0.1") == "hi-IN"
      assert Locale.resolve(nil, "hi-IN;q=oops") == "hi-IN"
    end
  end

  describe "plug" do
    test "sets the Gettext locale, the assign and the session" do
      conn = call("hi-IN")
      assert conn.assigns.locale == "hi-IN"
      assert Gettext.get_locale() == "hi"
      assert Plug.Conn.get_session(conn, "dwarpal_locale") == "hi-IN"
    end

    test "prefers the signed-in user's locale" do
      conn = call("hi-IN", %{locale: "en-IN"})
      assert conn.assigns.locale == "en-IN"
      assert Gettext.get_locale() == "en"
    end
  end

  describe "from_session/2" do
    test "the user, then the session, then the default" do
      assert Locale.from_session(%{locale: "hi-IN"}, %{}) == "hi-IN"
      assert Locale.from_session(nil, %{"dwarpal_locale" => "hi-IN"}) == "hi-IN"
      assert Locale.from_session(nil, %{"dwarpal_locale" => "xx"}) == "en-IN"
      assert Locale.from_session(nil, %{}) == "en-IN"
    end
  end

  test "with_locale/2 restores the previous locale and defaults a nil one" do
    Gettext.put_locale("en")
    assert Locale.with_locale("hi-IN", fn -> Gettext.get_locale() end) == "hi"
    assert Gettext.get_locale() == "en"
    assert Locale.with_locale(nil, fn -> Gettext.get_locale() end) == "en"
  end

  test "language/1 takes the part before the region" do
    assert Locale.language("hi-IN") == "hi"
    assert Locale.language("pt_BR") == "pt"
    assert Locale.language("EN") == "en"
  end
end
