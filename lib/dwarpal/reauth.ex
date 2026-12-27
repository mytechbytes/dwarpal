defmodule Dwarpal.Reauth do
  @moduledoc """
  Asking a signed-in person to prove who they are again before something
  sensitive (SE-12 to SE-16).

      # A controller
      plug :require_recent_auth, 15          # import Dwarpal.Reauth

      # A LiveView
      on_mount {Dwarpal.Auth.LiveHooks, {:require_recent_auth, 15}}

  Proof is their password, an authenticator code or a passkey. Someone with none
  of those is emailed a one-time link. Failures count towards the account
  lockout.

  `config :dwarpal, reauth: [enabled: true]` also guards the sensitive actions on
  the generated screens. Your own uses of the plug and hook apply either way.
  """

  import Ecto.Query

  alias Dwarpal.{Accounts, Config, TwoFactor}
  alias Dwarpal.Accounts.{User, UserToken}

  @return_key :dwarpal_reauth_return_to
  @link_minutes 15

  @doc "True when the session proved who the person is in the last `minutes`."
  @spec recent?(User.t() | nil, pos_integer() | nil) :: boolean()
  def recent?(user, minutes \\ nil)
  def recent?(%User{authenticated_at: nil}, _minutes), do: false

  def recent?(%User{authenticated_at: at}, minutes),
    do: DateTime.diff(DateTime.utc_now(), at) < (minutes || minutes()) * 60

  def recent?(nil, _minutes), do: false

  @doc "The configured window, 15 minutes by default."
  @spec minutes() :: pos_integer()
  def minutes, do: Config.get([:reauth, :minutes])

  @doc "What the person can prove it with: `:password`, `:code`, `:passkey` or `:email`."
  @spec methods(User.t()) :: [:password | :code | :passkey | :email]
  def methods(%User{} = user) do
    methods =
      [
        password: user.hashed_password != nil and Config.get([:sign_in, :password, :enabled]),
        code: Dwarpal.Settings.enabled?("two_factor.enabled") and TwoFactor.enabled_for?(user),
        passkey: Dwarpal.Passkeys.enabled?() and Dwarpal.Passkeys.any?(user)
      ]
      |> Enum.filter(&elem(&1, 1))
      |> Keyword.keys()

    if methods == [], do: [:email], else: methods
  end

  @doc """
  Checks a `{:password, password}` or `{:code, code}` and marks the session.
  A wrong one counts towards the lockout; a locked account is refused.
  """
  @spec confirm(User.t(), {:password | :code, String.t()}) :: :ok | {:error, :invalid | :locked}
  def confirm(%User{} = user, {kind, value}) when kind in [:password, :code] do
    # Read again: the failure count and lock are not to be trusted from a socket.
    stored = Accounts.get_user(user.id)

    cond do
      is_nil(stored) or Accounts.locked?(stored) -> {:error, :locked}
      kind in methods(stored) and proof?(stored, kind, value) -> passed(stored, user)
      true -> failed(stored)
    end
  end

  defp proof?(user, :password, password), do: User.valid_password?(user, password)
  defp proof?(user, :code, code), do: TwoFactor.verify(user, code) == :ok

  defp passed(stored, user) do
    Accounts.clear_sign_in_failures(stored)
    touch(user)
  end

  defp failed(stored) do
    Accounts.register_sign_in_failure(stored)
    {:error, :invalid}
  end

  @doc false
  def refresh(%User{session_id: nil} = user), do: user

  def refresh(%User{session_id: id} = user) do
    case repo().get(UserToken, id) do
      nil -> %{user | authenticated_at: nil}
      row -> %{user | authenticated_at: row.authenticated_at || row.inserted_at}
    end
  end

  @doc "Marks the session as proved now. Call it after your own check, such as a passkey."
  @spec touch(User.t()) :: :ok
  def touch(%User{session_id: nil}), do: :ok

  def touch(%User{session_id: id, id: user_id}) do
    repo().update_all(from(t in UserToken, where: t.id == ^id and t.user_id == ^user_id),
      set: [authenticated_at: DateTime.utc_now(:second)]
    )

    :ok
  end

  @doc "Emails a one-time link. `url_fun` builds it from the token."
  @spec deliver_link(User.t(), (String.t() -> String.t())) :: :ok
  def deliver_link(%User{} = user, url_fun) do
    {token, row} = UserToken.build_email_token(user, "reauth", user.email)
    repo().insert!(row)
    Accounts.UserNotifier.deliver_reauth_instructions(user, url_fun.(token))
    :ok
  end

  @doc "Uses a link: the signed-in person's own, once, within #{@link_minutes} minutes."
  @spec confirm_link(User.t(), String.t()) :: :ok | {:error, :invalid}
  def confirm_link(%User{id: user_id} = user, token) do
    with {:ok, query} <- UserToken.verify_email_token_query(token, "reauth"),
         {%User{id: ^user_id}, row} <- repo().one(query),
         {1, _} <- repo().delete_all(from(t in UserToken, where: t.id == ^row.id)) do
      touch(user)
    else
      _ -> {:error, :invalid}
    end
  end

  @doc "Where the confirm screen is, returning to `return_to` afterwards."
  @spec path(String.t() | nil) :: String.t()
  def path(return_to) do
    base = Config.get([:reauth, :path])
    if return_to, do: base <> "?" <> URI.encode_query(return_to: return_to), else: base
  end

  @doc """
  A plug: `plug :require_recent_auth, 15`. Anyone who has not proved it lately is
  sent to confirm, and returns to the page they were on.
  """
  @spec require_recent_auth(Plug.Conn.t(), pos_integer() | keyword() | term()) :: Plug.Conn.t()
  def require_recent_auth(conn, opts) do
    {minutes, builtin?} =
      case opts do
        minutes when is_integer(minutes) -> {minutes, false}
        opts when is_list(opts) -> {opts[:minutes], opts[:builtin] == true}
        _ -> {nil, false}
      end

    cond do
      # Never while viewing as someone else, whatever `reauth` says.
      match?(%{impersonator: %User{}}, conn.assigns[:current_scope]) ->
        conn
        |> Plug.Conn.send_resp(403, "Not available while viewing as someone else.")
        |> Plug.Conn.halt()

      builtin? and not Config.get([:reauth, :enabled]) ->
        conn

      true ->
        check_recent(conn, minutes)
    end
  end

  defp check_recent(conn, minutes) do
    scope = conn.assigns[:current_scope]

    cond do
      is_nil(scope) or is_nil(scope.user) ->
        Dwarpal.Auth.require_authenticated_user(conn, [])

      recent?(scope.user, minutes) ->
        conn

      true ->
        conn
        |> Plug.Conn.put_session(@return_key, return_path(conn))
        |> Phoenix.Controller.redirect(to: path(nil))
        |> Plug.Conn.halt()
    end
  end

  @doc false
  # Where to go after confirming: a local path only.
  def return_to(params, session \\ %{}) do
    asked = params["return_to"] || session[Atom.to_string(@return_key)]

    case asked do
      "/" <> rest when rest == "" -> asked
      "/" <> <<first, _::binary>> when first not in [?/, ?\\] -> asked
      _ -> Config.get([:auth, :signed_in_path])
    end
  end

  # A form cannot be replayed, so after a POST go back to the page it was on.
  defp return_path(%{method: "GET"} = conn) do
    if conn.query_string == "",
      do: conn.request_path,
      else: conn.request_path <> "?" <> conn.query_string
  end

  defp return_path(conn) do
    with [referer | _] <- Plug.Conn.get_req_header(conn, "referer"),
         %URI{path: "/" <> _ = path} <- URI.parse(referer) do
      path
    else
      _ -> nil
    end
  end

  defp repo, do: Config.get(:repo)
end
