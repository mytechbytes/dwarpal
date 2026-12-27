defmodule Dwarpal.WebTest do
  use ExUnit.Case, async: false

  import Phoenix.LiveViewTest

  defmodule Words do
    use Gettext.Backend, otp_app: :dwarpal, priv: "test/support/web_gettext"
  end

  defmodule Screen do
    use Phoenix.Component
    use Dwarpal.Web, except: [badge: 1]

    def badge(assigns), do: ~H"<b>mine</b>"

    def page(assigns) do
      ~H"""
      <.badge />
      <.flash kind={:info} flash={%{"info" => "Saved"}} />
      """
    end
  end

  setup do
    original = Dwarpal.Config.get()
    locale = Gettext.get_locale()

    on_exit(fn ->
      Dwarpal.Config.load!(original)
      Gettext.put_locale(locale)
    end)

    :ok
  end

  test "an app can use its own component in place of one of the package's" do
    html = render_component(&Screen.page/1, %{})

    assert html =~ "mine</b>"
    assert html =~ "Saved"
  end

  test "the components speak the current language" do
    Gettext.put_locale("hi")
    assert render_component(&Screen.page/1, %{}) =~ ~s(aria-label="बंद करें")
  end

  test "your backend's words are used where it has them, and Dwarpal's where it does not" do
    Dwarpal.Config.load!(Keyword.put(Dwarpal.Config.get(), :web, gettext: Words))
    Gettext.put_locale("hi")

    assert render_component(&Screen.page/1, %{}) =~ ~s(aria-label="hide")
    assert Dwarpal.Web.Translate.translate("Edit", %{}) != "Edit"

    assert Dwarpal.Web.Translate.translate_plural("%{count} role", "%{count} roles", 2, []) =~ "2"
  end
end
