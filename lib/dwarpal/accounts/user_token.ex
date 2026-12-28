defmodule Dwarpal.Accounts.UserToken do
  @moduledoc """
  Server-side tokens for sessions and for single-use emailed links.

  Only a SHA-256 hash of each token is stored, so a database leak does not
  reveal usable tokens. Emailed tokens are URL-safe strings; session tokens are
  raw bytes kept in the session and cookie.
  """
  use Ecto.Schema
  import Ecto.Query

  alias Dwarpal.Accounts.{User, UserToken}

  @hash_algorithm :sha256
  @rand_size 32

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "dwarpal_user_tokens" do
    field :token, :binary
    field :context, :string
    field :sent_to, :string
    field :remember_me, :boolean, default: false
    field :user_agent, :string
    field :ip, :string
    field :last_used_at, :utc_datetime
    field :authenticated_at, :utc_datetime
    field :sso_workspace_id, :binary_id
    belongs_to :user, User, type: :binary_id

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc """
  Builds a session token. Returns the raw token for the cookie and the struct
  to insert, which holds only its hash.
  """
  def build_session_token(%User{id: user_id}, opts \\ []) do
    raw = :crypto.strong_rand_bytes(@rand_size)

    {raw,
     %UserToken{
       token: hash(raw),
       context: "session",
       user_id: user_id,
       remember_me: Keyword.get(opts, :remember_me, false),
       authenticated_at: DateTime.utc_now(:second),
       sso_workspace_id: Keyword.get(opts, :sso_workspace_id),
       user_agent: opts |> Keyword.get(:user_agent) |> truncate(255),
       ip: opts |> Keyword.get(:ip) |> truncate(45)
     }}
  end

  @doc "Query for the `{user, token}` a raw session token belongs to, if still valid."
  def verify_session_token_query(raw) when is_binary(raw) do
    session_days = Dwarpal.Config.get([:session, :ttl_days])
    remember_days = Dwarpal.Config.get([:session, :remember_me_days])

    from t in by_token_and_context_query(hash(raw), "session"),
      join: u in assoc(t, :user),
      where:
        (not t.remember_me and t.inserted_at > ago(^session_days, "day")) or
          (t.remember_me and t.inserted_at > ago(^remember_days, "day")),
      select: {u, t}
  end

  defp truncate(nil, _max), do: nil
  defp truncate(value, max) when is_binary(value), do: String.slice(value, 0, max)

  @doc "Query for the session tokens of a user that are still valid, newest first."
  def valid_sessions_query(%User{id: user_id}) do
    session_days = Dwarpal.Config.get([:session, :ttl_days])
    remember_days = Dwarpal.Config.get([:session, :remember_me_days])

    from t in UserToken,
      where: t.user_id == ^user_id and t.context == "session",
      where:
        (not t.remember_me and t.inserted_at > ago(^session_days, "day")) or
          (t.remember_me and t.inserted_at > ago(^remember_days, "day")),
      order_by: [desc: t.inserted_at, desc: t.id]
  end

  @doc """
  Builds an emailed token for `context`. Returns the URL-safe token for the
  link and the struct to insert.
  """
  def build_email_token(%User{id: user_id}, context, sent_to) do
    raw = :crypto.strong_rand_bytes(@rand_size)

    {Base.url_encode64(raw, padding: false),
     %UserToken{token: hash(raw), context: context, sent_to: sent_to, user_id: user_id}}
  end

  @doc """
  Query for the user an emailed token belongs to, if it is still valid and was
  sent to the user's current email.
  """
  def verify_email_token_query(token, context) when is_binary(token) do
    case Base.url_decode64(token, padding: false) do
      {:ok, raw} ->
        query =
          from t in by_token_and_context_query(hash(raw), context),
            join: u in assoc(t, :user),
            where: t.inserted_at > ago(^ttl_amount(context), ^ttl_unit(context)),
            where: t.sent_to == u.email,
            select: {u, t}

        {:ok, query}

      :error ->
        :error
    end
  end

  @doc """
  Query for a token inviting someone with no sign-in address to take one. The
  address is where it was sent.
  """
  def verify_enable_login_token_query(token) when is_binary(token) do
    case Base.url_decode64(token, padding: false) do
      {:ok, raw} ->
        query =
          from t in by_token_and_context_query(hash(raw), "enable_login"),
            join: u in assoc(t, :user),
            where: t.inserted_at > ago(^enable_login_days(), "day"),
            where: is_nil(u.email),
            select: {u, t}

        {:ok, query}

      :error ->
        :error
    end
  end

  @doc "How many days an invitation to sign in works."
  def enable_login_days, do: 7

  @doc """
  Query for a change-email token. It is valid when it was issued for
  `"change:<new email>"` and has not expired.
  """
  def verify_change_email_token_query(token, "change:" <> _ = context) when is_binary(token) do
    case Base.url_decode64(token, padding: false) do
      {:ok, raw} ->
        days = Dwarpal.Config.get([:tokens, :change_email_ttl_days])

        query =
          from t in by_token_and_context_query(hash(raw), context),
            where: t.inserted_at > ago(^days, "day")

        {:ok, query}

      :error ->
        :error
    end
  end

  @doc "Query for a token by its raw value and context."
  def by_token_and_context_query(hashed_token, context) do
    from UserToken, where: [token: ^hashed_token, context: ^context]
  end

  @doc "Query for every token of a user, optionally limited to `contexts`."
  def by_user_and_contexts_query(user, :all) do
    from t in UserToken, where: t.user_id == ^user.id
  end

  def by_user_and_contexts_query(user, [_ | _] = contexts) do
    from t in UserToken, where: t.user_id == ^user.id and t.context in ^contexts
  end

  @doc "Hashes a raw token for storage and lookup."
  def hash(raw), do: :crypto.hash(@hash_algorithm, raw)

  defp ttl_amount("magic_link"), do: Dwarpal.Config.get([:sign_in, :magic_link, :ttl_minutes])
  defp ttl_amount("reauth"), do: 15
  defp ttl_amount("confirm"), do: Dwarpal.Config.get([:tokens, :confirm_ttl_days])
  defp ttl_amount("reset_password"), do: Dwarpal.Config.get([:tokens, :reset_password_ttl_hours])

  defp ttl_unit("magic_link"), do: "minute"
  defp ttl_unit("reauth"), do: "minute"
  defp ttl_unit("confirm"), do: "day"
  defp ttl_unit("reset_password"), do: "hour"
end
