defmodule Dwarpal.LegacyHasher do
  @moduledoc """
  Lets people whose password was hashed by another system sign in, and moves
  their hash to Argon2 the first time they do.

  Dwarpal hashes new passwords with Argon2. An app that comes from another
  system (`mix phx.gen.auth` with bcrypt, a hosted service, an old app) has
  users whose hashes look different. Name a module that understands them:

      config :dwarpal,
        sign_in: [password: [legacy_hasher: Dwarpal.LegacyHasher.Bcrypt]]

  A module has two functions:

      defmodule MyApp.OldHasher do
        @behaviour Dwarpal.LegacyHasher

        @impl true
        def handles?("$2b$" <> _), do: true
        def handles?(_), do: false

        @impl true
        def verify(password, hash), do: MyApp.Old.check(password, hash)
      end

  When a password is right, `Dwarpal.Accounts.authenticate/3` replaces the old
  hash with an Argon2 one, so each person is moved the first time they sign in.
  Nothing else changes for them, and nobody is asked to reset a password. Hashes
  that are never used stay as they were; after enough time you can email those
  people a sign-in link, or leave them.

  A legacy hash is only checked, never created: new passwords, changed
  passwords and resets are always Argon2. Remove the setting when
  `Dwarpal.LegacyHasher.count/0` is zero.

  ## Timing

  `verify/2` should take about as long for a wrong password as for a right one,
  as bcrypt does. A hash that no module handles is checked against a dummy
  Argon2 hash, so an account with an unknown hash cannot be told apart by timing.
  """

  @doc "True when this hash is one the module can check."
  @callback handles?(hash :: String.t()) :: boolean()

  @doc "True when `password` matches `hash`."
  @callback verify(password :: String.t(), hash :: String.t()) :: boolean()

  @doc "The module set in config, or `nil`."
  @spec configured() :: module() | nil
  def configured, do: Dwarpal.Config.get([:sign_in, :password, :legacy_hasher])

  @doc "True when `hash` is one the configured legacy module handles."
  @spec legacy?(String.t() | nil) :: boolean()
  def legacy?(hash) when is_binary(hash) do
    case configured() do
      nil -> false
      module -> not argon2?(hash) and safe_handles?(module, hash)
    end
  end

  def legacy?(_hash), do: false

  @doc "Checks a password against a legacy hash. `false` when there is no module."
  @spec verify(String.t(), String.t()) :: boolean()
  def verify(password, hash) do
    case configured() do
      nil -> false
      module -> module.verify(password, hash) == true
    end
  end

  @doc "True when `hash` was made by Argon2."
  @spec argon2?(String.t()) :: boolean()
  def argon2?("$argon2" <> _), do: true
  def argon2?(_hash), do: false

  @doc """
  How many users still have a hash of a legacy kind. It reads every hash, so it
  is for a console or a release task, not a request.
  """
  @spec count() :: non_neg_integer()
  def count do
    import Ecto.Query, only: [from: 2]
    repo = Dwarpal.Config.get(:repo)

    from(u in Dwarpal.Accounts.User,
      where: not is_nil(u.hashed_password),
      select: u.hashed_password
    )
    |> repo.all()
    |> Enum.count(&legacy?/1)
  end

  defp safe_handles?(module, hash), do: module.handles?(hash) == true
end

if Code.ensure_loaded?(Bcrypt) do
  defmodule Dwarpal.LegacyHasher.Bcrypt do
    @moduledoc """
    Bcrypt hashes (`$2a$`, `$2b$`, `$2y$`), as `mix phx.gen.auth` wrote them
    before it moved to Argon2. Needs `{:bcrypt_elixir, "~> 3.0"}` in your own
    dependencies.

        config :dwarpal,
          sign_in: [password: [legacy_hasher: Dwarpal.LegacyHasher.Bcrypt]]
    """
    @behaviour Dwarpal.LegacyHasher

    @impl true
    def handles?(<<"$2", variant, "$", _::binary>>) when variant in [?a, ?b, ?y], do: true
    def handles?(_hash), do: false

    @impl true
    def verify(password, hash), do: Bcrypt.verify_pass(password, hash)
  end
end
