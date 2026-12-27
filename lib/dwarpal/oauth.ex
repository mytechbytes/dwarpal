defmodule Dwarpal.OAuth do
  @moduledoc """
  The browser flow for signing in with Google and Microsoft (ID-03, ID-04).

  The host app owns two routes per provider, a request and a callback, and
  calls into this module from them:

      def request(conn, %{"provider" => provider}) do
        case Dwarpal.OAuth.authorize(conn, provider, callback_url(provider)) do
          {:ok, conn, url} -> redirect(conn, external: url)
          {:error, reason} -> # flash and redirect
        end
      end

      def callback(conn, %{"provider" => provider} = params) do
        case Dwarpal.OAuth.callback(conn, provider, params, callback_url(provider)) do
          {conn, {:signed_in, user, status}} -> Dwarpal.Auth.log_in_user(conn, user)
          {conn, {:needs_link, email}} -> # ask them to sign in first
          {conn, {:linked, provider}} -> # back to settings
          {conn, {:error, reason}} -> # flash and redirect
        end
      end

  The protocol work (state, nonce, PKCE, token exchange and checking the
  `id_token` signature) is done by the `Assent` strategy named in
  `sign_in.google.strategy` and `sign_in.microsoft.strategy`.

  ## Trust in the provider's email

  Google's `email_verified` claim is trusted. Microsoft's `email` claim is
  not, by default: a Microsoft account owner can set an unverified address, so
  it is treated as unverified and never used to link to an existing account by
  itself.

  If you control the accounts that sign in, you can trust Microsoft's address
  for chosen tenants (`sign_in.microsoft.trusted_tenants`): `:personal` for
  personal Microsoft accounts, and tenant ids for your own organisation. A
  trusted address is treated as verified, so it signs the person in to an
  existing account with that email and creates new accounts already verified.
  Use `email_claim: "preferred_username"` to read the sign-in name instead of
  the optional `email` claim. A tenant you do not control must not be listed:
  anyone who can set an address there could take over the matching account.
  """

  # The tenant id Microsoft gives every personal (consumer) account.
  @personal_tenant "9188040d-6c67-4c5b-b112-36a3c8acb7d6"

  import Plug.Conn

  require Logger

  alias Dwarpal.Identities

  @session_key :dwarpal_oauth
  @pending_key :dwarpal_pending_identity
  @providers [:google, :microsoft]

  @type result ::
          {:signed_in, Dwarpal.Accounts.User.t(), :existing | :created | :linked}
          | {:needs_link, email :: String.t()}
          | {:linked, Identities.provider()}
          | {:error, atom()}

  @doc "The providers that are switched on now (config default, or a runtime override)."
  @spec enabled_providers() :: [Identities.provider()]
  def enabled_providers do
    Enum.filter(@providers, &enabled?/1)
  end

  @doc """
  True when sign-in with `provider` is on: its `sign_in.<provider>` flag is on
  (the config default, or a runtime override via `Dwarpal.Settings`) **and**
  its `client_id` and `client_secret` are configured. A missing credential
  keeps it off whatever the flag says.
  """
  def enabled?(provider) when provider in @providers,
    do: Dwarpal.Settings.enabled?("sign_in.#{provider}")

  def enabled?(_), do: false

  @doc """
  Parses a provider name from a URL. Returns `{:ok, provider}` for an enabled
  provider and `:error` otherwise.
  """
  @spec parse_provider(term()) :: {:ok, Identities.provider()} | :error
  def parse_provider(name) when is_binary(name) do
    case Enum.find(@providers, &(Atom.to_string(&1) == name)) do
      nil -> :error
      provider -> if enabled?(provider), do: {:ok, provider}, else: :error
    end
  end

  def parse_provider(name) when name in @providers, do: parse_provider(Atom.to_string(name))
  def parse_provider(_), do: :error

  @doc """
  Starts the flow. Keeps the provider's session params (state, nonce, PKCE
  verifier) in the Plug session and returns the URL to send the browser to.

  ## Options

    * `:intent` - `:sign_in` (default) or `:link`, to add the provider to the
      signed-in user's account.
  """
  @spec authorize(Plug.Conn.t(), term(), String.t(), keyword()) ::
          {:ok, Plug.Conn.t(), String.t()} | {:error, :provider_disabled | :provider_error}
  def authorize(conn, provider, redirect_uri, opts \\ []) do
    with {:ok, provider} <- parse_provider(provider) |> or_disabled(),
         {:ok, %{url: url, session_params: session_params}} <-
           provider
           |> strategy_config(redirect_uri)
           |> then(&strategy(provider).authorize_url(&1))
           |> log_error(provider) do
      state = %{
        provider: provider,
        session_params: session_params,
        intent: Keyword.get(opts, :intent, :sign_in)
      }

      {:ok, put_session(conn, @session_key, state), url}
    else
      {:error, :provider_disabled} -> {:error, :provider_disabled}
      _ -> {:error, :provider_error}
    end
  end

  @doc """
  Finishes the flow from the provider's redirect back.

  Returns the connection, with its session updated, and a result:

    * `{:signed_in, user, status}` - sign the user in with `Dwarpal.Auth`.
    * `{:needs_link, email}` - an account with this email exists. The identity
      is held in the session, and links when the user signs in to that account.
    * `{:linked, provider}` - the provider was added to the signed-in user.
    * `{:error, reason}` - one of `:provider_disabled`, `:invalid_session`,
      `:provider_error`, `:no_email`, `:identity_taken`, `:already_linked`,
      `:not_signed_in` or `:invalid_user`.
  """
  @spec callback(Plug.Conn.t(), term(), map(), String.t()) :: {Plug.Conn.t(), result()}
  def callback(conn, provider, params, redirect_uri) do
    saved = get_session(conn, @session_key)
    conn = delete_session(conn, @session_key)

    with {:ok, provider} <- parse_provider(provider) |> or_disabled(),
         {:ok, %{session_params: session_params, intent: intent}} <- check_saved(saved, provider),
         {:ok, claims} <- fetch_claims(provider, params, session_params, redirect_uri) do
      finish(conn, provider, intent, claims)
    else
      {:error, reason} -> {conn, {:error, reason}}
    end
  end

  defp finish(conn, provider, :link, claims) do
    case conn.assigns[:current_scope] do
      %{user: %{} = user} ->
        case Identities.link_identity(user, provider, claims) do
          {:ok, _identity} -> {conn, {:linked, provider}}
          {:error, :taken} -> {conn, {:error, :identity_taken}}
          {:error, :already_linked} -> {conn, {:error, :already_linked}}
          {:error, :impersonating} -> {conn, {:error, :invalid_user}}
          {:error, _changeset} -> {conn, {:error, :invalid_user}}
        end

      _ ->
        {conn, {:error, :not_signed_in}}
    end
  end

  defp finish(conn, provider, _sign_in, claims) do
    if is_binary(claims[:email]) and Dwarpal.Sso.enforced_for?(claims[:email]) do
      # The email's domain is under enforced SSO (ID-14), so no social sign-in.
      {conn, {:error, :sso_required}}
    else
      sign_in_with_claims(conn, provider, claims)
    end
  end

  defp sign_in_with_claims(conn, provider, claims) do
    case Identities.sign_in_with_provider(provider, claims) do
      {:ok, user, status} ->
        {conn, {:signed_in, user, status}}

      {:needs_link, pending} ->
        {put_session(conn, @pending_key, pending), {:needs_link, pending.email}}

      {:error, :no_email} ->
        {conn, {:error, :no_email}}

      {:error, %Ecto.Changeset{}} ->
        {conn, {:error, :invalid_user}}
    end
  end

  @doc "The identity held after a `{:needs_link, _}` result, or `nil`."
  def pending_identity(conn), do: get_session(conn, @pending_key)

  @doc false
  def pending_session_key, do: @pending_key

  defp check_saved(%{provider: provider} = saved, provider), do: {:ok, saved}
  defp check_saved(_saved, _provider), do: {:error, :invalid_session}

  defp fetch_claims(provider, params, session_params, redirect_uri) do
    config =
      provider
      |> strategy_config(redirect_uri)
      |> Keyword.put(:session_params, session_params)

    case provider |> strategy() |> then(& &1.callback(config, params)) |> log_error(provider) do
      {:ok, %{user: user}} -> normalize(provider, user)
      _ -> {:error, :provider_error}
    end
  end

  @doc false
  # Turns the provider's claims into the map `Dwarpal.Identities` expects.
  def normalize(provider, %{"sub" => sub} = claims) when is_binary(sub) and sub != "" do
    email = claims |> Map.get(email_claim(provider)) |> clean_email()

    {:ok,
     %{
       uid: sub,
       email: email,
       email_verified: email != nil and trusted_email?(provider, claims),
       name: claims["name"],
       avatar_url: claims["picture"]
     }}
  end

  def normalize(_provider, _claims), do: {:error, :provider_error}

  defp clean_email(email) when is_binary(email) do
    case String.trim(email) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp clean_email(_), do: nil

  defp trusted_email?(:google, claims), do: claims["email_verified"] == true

  defp trusted_email?(:microsoft, claims) do
    tenants =
      [:sign_in, :microsoft, :trusted_tenants]
      |> Dwarpal.Config.get()
      |> Enum.map(fn
        :personal -> @personal_tenant
        id -> String.downcase(id)
      end)

    tenant = claims["tid"]
    is_binary(tenant) and String.downcase(tenant) in tenants
  end

  defp email_claim(:microsoft), do: Dwarpal.Config.get([:sign_in, :microsoft, :email_claim])
  defp email_claim(_provider), do: "email"

  defp strategy(provider), do: Dwarpal.Config.get([:sign_in, provider, :strategy])

  defp strategy_config(provider, redirect_uri) do
    credentials = Dwarpal.Config.get(provider) || []

    base = [
      client_id: credentials[:client_id],
      client_secret: credentials[:client_secret],
      redirect_uri: redirect_uri
    ]

    case provider do
      :google ->
        base

      :microsoft ->
        # The default `form_post` callback is a cross-site POST, which does not
        # carry the session cookie, so ask for a plain redirect instead.
        base ++
          [
            tenant_id: Dwarpal.Config.get([:sign_in, :microsoft, :tenant]),
            authorization_params: [scope: "email profile", response_mode: "query"]
          ]
    end
  end

  defp or_disabled({:ok, provider}), do: {:ok, provider}
  defp or_disabled(:error), do: {:error, :provider_disabled}

  # The provider's error can hold tokens or claims, so only its kind is logged.
  defp log_error({:ok, _} = ok, _provider), do: ok

  defp log_error({:error, error}, provider) do
    Logger.warning("sign in with #{provider} failed: #{error_kind(error)}")
    {:error, error}
  end

  defp error_kind(%module{}), do: inspect(module)
  defp error_kind(other) when is_atom(other), do: inspect(other)
  defp error_kind(_), do: "unknown error"
end
