defmodule Dwarpal.BrandTest do
  use ExUnit.Case, async: false

  import Dwarpal.ConfigHelpers

  alias Dwarpal.Config.Schema
  alias Dwarpal.Web.ErrorHTML

  doctest Dwarpal.Brand

  defp page(template, assigns \\ %{}) do
    {:safe, html} = ErrorHTML.render(template, assigns)
    html
  end

  test "takes a hex colour only" do
    assert Schema.validate_color("#abc") == {:ok, "#abc"}
    assert Schema.validate_color("#17634f") == {:ok, "#17634f"}

    for bad <- ["red", "#12", "#17634f;}</style>", 7] do
      assert {:error, _} = Schema.validate_color(bad)
    end
  end

  defp css(colors), do: Dwarpal.Web.Brand.css(Map.new(colors))

  test "writes no style until a colour is set" do
    assert css([]) == ""
    css = css(primary: "#aa0000")
    assert css =~ "--c-primary:#aa0000"
    assert css =~ ~s([data-theme="dark"])
    assert css =~ ":root:not([data-theme])"
    refute css =~ "--c-sidebar:"
    refute css =~ "--c-accent"
  end

  test "each colour sets its own part, and only that" do
    accent = css(accent: "#0000aa")
    assert accent =~ "--c-accent:#0000aa"
    refute accent =~ "--c-primary"

    panel = css(primary: "#aa0000", tertiary: "#001122")
    # The later declaration is the one a browser takes.
    assert [_, after_primary] = String.split(panel, "--c-on-brand:", parts: 2)
    assert after_primary =~ "--c-brand:#001122"

    sidebar = css(secondary: "#101010")
    assert sidebar =~ "--c-sidebar:#101010"
    assert sidebar =~ "--c-on-sidebar-strong:#ffffff"
    # For the light theme only, until the dark one is chosen.
    refute sidebar =~ ~s([data-theme="dark"])
    refute sidebar =~ "prefers-color-scheme: dark"
  end

  test "takes colours of its own for the dark theme" do
    css = css(primary: "#aa0000", dark: %{primary: "#ff8888", secondary: "#000000"})
    assert css =~ "--c-primary:#aa0000"
    # After the worked-out one, so a browser takes it.
    [_, dark] = String.split(css, ~s([data-theme="dark"]{), parts: 2)
    [rule, _] = String.split(dark, "}", parts: 2)
    assert rule |> String.split("--c-primary:") |> List.last() =~ ~r/\A#ff8888;/
    assert css =~ "--c-sidebar:#000000"

    only_dark = css(dark: %{accent: "#00ff00"})
    assert only_dark =~ "--c-accent:#00ff00"
    refute only_dark =~ ~s([data-theme="light"])
  end

  test "reads the four colours from the config" do
    put_config(brand: [primary: "#111111", dark: [secondary: "#222222"]])

    assert %{primary: "#111111", secondary: nil, dark: %{secondary: "#222222", primary: nil}} =
             Dwarpal.Brand.colors()
  end

  test "a logo can be a full address, or none" do
    assert Dwarpal.Brand.logo_url() == nil
    put_config(brand: [logo: "https://cdn.example.com/logo.png"])
    assert Dwarpal.Brand.logo_url() == "https://cdn.example.com/logo.png"
  end

  test "each status has its own words, in the brand's colour" do
    put_config(brand: [primary: "#aa0000"])

    for {status, title} <- [
          {"401", "Sign in needed"},
          {"403", "Not allowed"},
          {"404", "Page not found"},
          {"429", "Too many requests"},
          {"500", "Something went wrong"},
          {"418", "a teapot"}
        ] do
      html = page(status <> ".html")
      assert html =~ title
      assert html =~ "background:#aa0000"
      assert html =~ status
    end
  end

  test "is in the request's language, and names a switched-off app" do
    assert page("404.html", %{conn: %{assigns: %{locale: "hi-IN"}}}) =~ "पेज नहीं मिला"

    reason = %Dwarpal.Apps.NotEnabledError{name: "<Invoices>"}
    assert page("403.html", %{reason: reason}) =~ "&lt;Invoices&gt; is not enabled"
  end
end
