defmodule Dwarpal.Test.FakeStrategy do
  @moduledoc """
  A stand-in for an `Assent` strategy, for tests of code that signs in with
  Google or Microsoft. No network is used.

  Point the provider at it in the test config:

      config :dwarpal,
        sign_in: [
          google: [enabled: true, strategy: Dwarpal.Test.FakeStrategy]
        ],
        google: [client_id: "test", client_secret: "test"]

  Then, in the test, say who the provider will report:

      Dwarpal.TestHelpers.stub_oauth_user(%{"sub" => "g-1", "email" => "a@b.com", "email_verified" => true})

  The stub lives in the test process, so call it from the test itself. The
  callback must carry `"state" => "fake-state"`, as a real provider's would.
  """

  @state "fake-state"

  @doc false
  def state, do: @state

  @doc false
  def authorize_url(config) do
    query =
      URI.encode_query(%{
        client_id: config[:client_id],
        redirect_uri: config[:redirect_uri],
        state: @state
      })

    {:ok,
     %{
       url: "https://provider.test/authorize?" <> query,
       session_params: %{state: @state}
     }}
  end

  @doc false
  def callback(config, params) do
    with %{state: @state} <- config[:session_params],
         @state <- params["state"],
         {:ok, claims} <- Process.get(:dwarpal_fake_oauth_user, {:error, :no_stub}) do
      {:ok, %{user: claims, token: %{}}}
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :invalid_state}
    end
  end
end
