defmodule HostAppWeb.I18nTest do
  use HostAppWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Dwarpal.Accounts

  describe "visitors" do
    test "get English by default", %{conn: conn} do
      conn = get(conn, ~p"/users/log-in")
      html = html_response(conn, 200)
      assert html =~ ~r/<html[^>]* lang="en"/
      assert html =~ "Forgot your password?"
    end

    test "get the language of their browser", %{conn: conn} do
      conn =
        conn
        |> put_req_header("accept-language", "hi-IN,hi;q=0.9,en;q=0.5")
        |> get(~p"/users/log-in")

      html = html_response(conn, 200)
      assert html =~ ~r/<html[^>]* lang="hi"/
      assert html =~ "पासवर्ड भूल गए?"
      refute html =~ "Forgot your password?"
    end

    test "keep that language when the page connects", %{conn: conn} do
      conn = conn |> put_req_header("accept-language", "hi-IN") |> get(~p"/users/log-in")
      {:ok, _lv, html} = live(conn)
      assert html =~ "पासवर्ड भूल गए?"
    end

    test "an unsupported language falls back to English", %{conn: conn} do
      conn = conn |> put_req_header("accept-language", "fr-FR") |> get(~p"/users/log-in")
      assert html_response(conn, 200) =~ "Forgot your password?"
    end
  end

  describe "signed-in users" do
    setup :register_and_log_in_user

    test "see the language they saved, whatever the browser says", %{conn: conn, user: user} do
      {:ok, _} = Accounts.update_user_profile(user, %{locale: "hi-IN"})

      {:ok, _lv, html} =
        conn |> put_req_header("accept-language", "en-IN") |> live(~p"/users/settings")

      assert html =~ "खाता सेटिंग"
      assert html =~ ~r/<html[^>]* lang="hi"/
    end

    test "see English when that is what they saved", %{conn: conn, user: user} do
      {:ok, _} = Accounts.update_user_profile(user, %{locale: "en-IN"})

      {:ok, _lv, html} =
        conn |> put_req_header("accept-language", "hi-IN") |> live(~p"/users/settings")

      assert html =~ "Account settings"
    end

    test "see workspace pages in their language", %{conn: conn, user: user} do
      {:ok, user} = Accounts.update_user_profile(user, %{locale: "hi-IN"})
      workspace = Dwarpal.TestHelpers.workspace_fixture(user, %{name: "Acme", slug: "i18n-ws"})

      {:ok, lv, _} = live(conn, ~p"/w/#{workspace.slug}/members")
      assert render(lv) =~ "सदस्य"
    end
  end

  describe "the Hindi catalog" do
    test "has a translation for every message" do
      for domain <- ["default", "errors"] do
        po = Expo.PO.parse_file!("priv/gettext/hi/LC_MESSAGES/#{domain}.po")

        untranslated =
          for %{msgid: id, msgstr: str} = message <- po.messages,
              not translated?(message),
              do: {id, str}

        assert untranslated == [], "untranslated in hi/#{domain}.po: #{inspect(untranslated)}"
      end
    end

    test "keeps the placeholders of the English text" do
      po = Expo.PO.parse_file!("priv/gettext/hi/LC_MESSAGES/default.po")

      for %Expo.Message.Singular{msgid: id, msgstr: str} <- po.messages do
        assert placeholders(id) == placeholders(str), "placeholders differ for #{inspect(id)}"
      end
    end
  end

  defp translated?(%Expo.Message.Singular{msgstr: str}), do: IO.iodata_to_binary(str) != ""

  defp translated?(%Expo.Message.Plural{msgstr: forms}),
    do: Enum.all?(forms, fn {_n, str} -> IO.iodata_to_binary(str) != "" end)

  defp placeholders(text) do
    Regex.scan(~r/%\{(\w+)\}/, IO.iodata_to_binary(text)) |> Enum.map(&List.last/1) |> Enum.sort()
  end
end
