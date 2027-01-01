defmodule Dwarpal.Workspaces.DestinationTest do
  use ExUnit.Case, async: true

  alias Dwarpal.Workspaces.Destination

  test "a path stays on this host, and a full address leaves it" do
    assert Destination.to("/w/acme") == [to: "/w/acme"]
    assert Destination.to("https://acme.example.com/") == [external: "https://acme.example.com/"]
  end

  test "navigating keeps the page for a path, and loads afresh for another host" do
    socket = %Phoenix.LiveView.Socket{}

    assert {:live, :redirect, %{to: "/w/acme"}} =
             Destination.navigate(socket, "/w/acme").redirected

    assert {:redirect, %{external: "https://acme.example.com/"}} =
             Destination.navigate(socket, "https://acme.example.com/").redirected
  end
end
