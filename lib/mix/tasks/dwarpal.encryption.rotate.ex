defmodule Mix.Tasks.Dwarpal.Encryption.Rotate do
  @shortdoc "Moves stored secrets to the current encryption key"

  @moduledoc """
  Re-encrypts the secrets that are still under an earlier key.

      mix dwarpal.encryption.rotate --dry-run
      mix dwarpal.encryption.rotate

  Before running it, set the new key as `encryption_key` and list the old one
  in `previous_encryption_keys`:

      config :dwarpal,
        encryption_key: System.fetch_env!("DWARPAL_ENCRYPTION_KEY"),
        previous_encryption_keys: [System.fetch_env!("DWARPAL_OLD_ENCRYPTION_KEY")]

  Remove the old key once nothing is left under it. See
  `Dwarpal.Crypto.Rotation`.

  ## Options

    * `--dry-run` - count, and change nothing.
  """
  use Mix.Task

  alias Dwarpal.Crypto.Rotation

  @impl Mix.Task
  def run(args) do
    {opts, _argv} = OptionParser.parse!(args, strict: [dry_run: :boolean])
    Mix.Task.run("app.start")

    unless Dwarpal.Crypto.configured?(), do: Mix.raise("encryption_key is not set")

    result = if opts[:dry_run], do: Rotation.check(), else: Rotation.run()
    moved = if opts[:dry_run], do: "Would move:", else: "Moved:"

    Mix.shell().info("""
    #{String.pad_trailing(moved, 16)}#{result.moved}
    Already current: #{result.current}
    Unreadable:      #{result.unreadable}
    """)

    if result.unreadable > 0 do
      Mix.raise(
        "#{result.unreadable} secret(s) fit no configured key. Add the key they were " <>
          "written with to previous_encryption_keys."
      )
    end
  end
end
