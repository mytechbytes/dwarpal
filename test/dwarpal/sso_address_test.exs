defmodule Dwarpal.SsoAddressTest do
  # async: false — reads and sets the global sso config.
  use ExUnit.Case, async: false

  import Dwarpal.ConfigHelpers

  alias Dwarpal.Sso.HTTPAdapter
  alias Dwarpal.Webhooks.Address
  alias Dwarpal.Workspaces.SsoConnection

  @private [
    "https://localhost/",
    "https://127.0.0.1/",
    "https://10.0.0.5/idp",
    "https://169.254.169.254/latest/meta-data",
    "https://[::1]/",
    "https://idp.internal/"
  ]

  defp changeset(url),
    do: SsoConnection.changeset(%SsoConnection{}, %{discovery_url: url, client_id: "id"})

  test "a provider on a private address cannot be configured or called" do
    for url <- @private do
      refute changeset(url).valid?, url
      refute Address.safe_url?(url), url
      assert HTTPAdapter.request(:get, url, nil, [], []) == {:error, :address_not_allowed}, url
    end
  end

  test "a public https address is allowed and connected to as checked" do
    test = self()

    plug = fn conn ->
      send(test, {:called, conn.host})
      Plug.Conn.send_resp(conn, 200, "ok")
    end

    assert changeset("https://93.184.216.34/").valid?
    assert Address.safe_url?("https://93.184.216.34/")
    refute Address.safe_url?("http://93.184.216.34/")

    assert {:ok, %{status: 200}} =
             HTTPAdapter.request(:get, "https://93.184.216.34/x", nil, [], plug: plug)

    assert_received {:called, "93.184.216.34"}
  end

  test "private addresses can be allowed" do
    put_config(sso: [allow_private_addresses: true])

    assert changeset("https://10.0.0.5/idp").valid?
  end
end
