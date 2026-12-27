defmodule Dwarpal.Web.PathsTest do
  use ExUnit.Case, async: true

  import Dwarpal.Web.Paths

  test "encodes what is put into a path, so it stays one segment" do
    assert ~p"/w/#{"a/b c"}/members" =~ "/w/a%2Fb%20c/members"
  end

  test "encodes a query, from a map or one value" do
    assert ~p"/members?#{%{q: "a&b"}}" =~ "/members?q=a%26b"
    assert ~p"/members?page=#{2}&q=#{"x=y"}" =~ "/members?page=2&q=x%3Dy"
  end

  test "url/1 is the whole address" do
    assert url(~p"/users/log-in") == Dwarpal.Config.get(:endpoint).url() <> ~p"/users/log-in"
  end
end
