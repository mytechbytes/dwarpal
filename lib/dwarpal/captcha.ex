defmodule Dwarpal.Captcha do
  @moduledoc """
  A check that a person, not a script, is behind a request, such as Cloudflare
  Turnstile or hCaptcha.

  Dwarpal calls a module you write before it does the work of sign-in,
  registration, a sign-in link or a password reset. The module says whether the
  check passed:

      defmodule MyApp.Turnstile do
        @behaviour Dwarpal.Captcha

        @impl true
        def verify(token, %{ip: ip}), do: MyApp.Turnstile.siteverify(token, ip)

        # Optional: ask only after a few failures from this address. Look at
        # `ip` and `email` only, never at whether `user` exists.
        @impl true
        def required?(%{action: :sign_in, ip: ip}), do: MyApp.Failures.recent?(ip)
        def required?(_context), do: true
      end

      config :dwarpal, captcha: [module: MyApp.Turnstile, param: "cf-turnstile-response"]

  Dwarpal shows no widget, since each service has its own script. Add it to the
  generated screens' forms; the screens read the answer from the request
  parameter named by `:param` (default `"captcha_token"`) with `token/1` and
  pass it on.

  Calls to `Dwarpal.Accounts` that take a captcha:

    * `authenticate/3`, `request_login_link/3`, `request_password_reset/3` and
      `sign_up/3` accept `captcha: token`. They return `{:error, :captcha}` when
      the check is needed and fails.

  `:actions` limits which actions are checked (default: all four).

  ## Context

  Both callbacks get a map with `:action` (`:sign_in`, `:registration`,
  `:login_link` or `:password_reset`), `:ip`, `:email` and `:user`, the account
  for the email or `nil`. Take care that `verify/2` and `required?/1` do not
  reveal whether an account exists: `:user` is there so you can ask for the
  check after failures, not to treat known and unknown addresses differently.
  """

  @type action :: :sign_in | :registration | :login_link | :password_reset
  @type context :: %{
          action: action(),
          ip: String.t() | nil,
          email: String.t() | nil,
          user: struct() | nil
        }

  @doc "True when `token` shows a person is there."
  @callback verify(token :: String.t() | nil, context()) :: :ok | {:error, term()}

  @doc "Whether the check is needed for this request. Defaults to always."
  @callback required?(context()) :: boolean()

  @optional_callbacks required?: 1

  @actions [:sign_in, :registration, :login_link, :password_reset]

  @doc "Every action that can be checked."
  def actions, do: @actions

  @doc "The module set in config, or `nil`."
  @spec configured() :: module() | nil
  def configured, do: Dwarpal.Config.get([:captcha, :module])

  @doc """
  Reads the captcha answer from request parameters, using the configured
  parameter name.
  """
  @spec token(map()) :: String.t() | nil
  def token(params) when is_map(params) do
    case Map.get(params, Dwarpal.Config.get([:captcha, :param])) do
      value when is_binary(value) and value != "" -> value
      _ -> nil
    end
  end

  @doc """
  Runs the check for `action`. `:ok` when no module is set, the action is not
  one to check, `required?/1` says no, or `verify/2` passes; `{:error,
  :captcha}` otherwise.
  """
  @spec check(action(), String.t() | nil, map()) :: :ok | {:error, :captcha}
  def check(action, token, context \\ %{}) do
    module = configured()

    if module && action in Dwarpal.Config.get([:captcha, :actions]) do
      context = Map.merge(%{ip: nil, email: nil, user: nil}, Map.put(context, :action, action))

      if required?(module, context) and module.verify(token, context) != :ok,
        do: {:error, :captcha},
        else: :ok
    else
      :ok
    end
  end

  defp required?(module, context) do
    # `function_exported?/3` is false for a module that is not loaded yet, which
    # happens in dev and tests, so load it first.
    if Code.ensure_loaded?(module) and function_exported?(module, :required?, 1),
      do: module.required?(context),
      else: true
  end
end
