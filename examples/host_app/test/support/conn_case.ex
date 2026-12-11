defmodule HostAppWeb.ConnCase do
  @moduledoc """
  This module defines the test case to be used by
  tests that require setting up a connection.

  Such tests rely on `Phoenix.ConnTest` and also
  import other functionality to make it easier
  to build common data structures and query the data layer.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use HostAppWeb.ConnCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      # The default endpoint for testing
      @endpoint HostAppWeb.Endpoint

      use HostAppWeb, :verified_routes

      # Import conveniences for testing with connections
      import Plug.Conn
      import Phoenix.ConnTest
      import Phoenix.LiveViewTest
      import Dwarpal.TestHelpers
      import HostAppWeb.ConnCase
    end
  end

  setup tags do
    HostApp.DataCase.setup_sandbox(tags)
    # Each test has its own client address, so the sign-in rate limit, which
    # counts per address, is not shared between tests.
    n = System.unique_integer([:positive])
    ip = {10, rem(n, 250) + 1, rem(div(n, 250), 250) + 1, rem(div(n, 62_500), 250) + 1}

    conn =
      %{Phoenix.ConnTest.build_conn() | remote_ip: ip}
      |> Plug.Test.put_peer_data(%{address: ip, port: 40_000, ssl_cert: nil})

    {:ok, conn: conn}
  end

  @doc "Signs in a confirmed user: `setup :register_and_log_in_user`."
  def register_and_log_in_user(%{conn: conn} = context) do
    user = Dwarpal.TestHelpers.confirmed_user_fixture()
    opts = if context[:remember_me], do: [remember_me: true], else: []
    %{conn: Dwarpal.TestHelpers.log_in_user(conn, user, opts), user: user}
  end
end
