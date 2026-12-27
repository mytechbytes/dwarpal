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

  test "writes no style until a colour is set" do
    assert Dwarpal.Web.Brand.css(nil) == ""
    css = Dwarpal.Web.Brand.css("#aa0000")
    assert css =~ "--c-primary:#aa0000"
    assert css =~ ~s([data-theme="dark"])
    assert css =~ ":root:not([data-theme])"
  end

  test "a logo can be a full address, or none" do
    assert Dwarpal.Brand.logo_url() == nil
    put_config(brand: [logo: "https://cdn.example.com/logo.png"])
    assert Dwarpal.Brand.logo_url() == "https://cdn.example.com/logo.png"
  end

  test "each status has its own words, in the brand's colour" do
    put_config(brand: [color: "#aa0000"])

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
