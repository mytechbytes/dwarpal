defmodule Mix.Tasks.Dwarpal.ServiceToken do
  @shortdoc "Creates, lists or revokes service tokens for server-to-server calls"

  @moduledoc """
  Provisions service tokens (TK-02) from the command line, so an operator can
  issue a credential for a worker or another backend without an IEx console.

      mix dwarpal.service_token create worker
      mix dwarpal.service_token create worker --scopes reports:read,reports:write
      mix dwarpal.service_token create worker --expires-in-days 90
      mix dwarpal.service_token list
      mix dwarpal.service_token revoke <id>

  `create` prints the raw token once — it is never recoverable, so copy it into
  the service's configuration straight away. Without `--expires-in-days` the
  token never expires. `--scopes` is a comma-separated list; `*` grants full
  access.

  Service tokens stay off until `token_signing_secret` is set and
  `service_tokens.enabled` is on; `create` refuses while the feature is off.

  The app and its repo are started, so a database must be reachable with the
  usual environment set.
  """
  use Mix.Task

  @usage """
  Usage:
    mix dwarpal.service_token create <name> [--scopes a,b] [--expires-in-days N]
    mix dwarpal.service_token list
    mix dwarpal.service_token revoke <id>\
  """

  @impl Mix.Task
  def run(args) do
    {opts, argv} =
      OptionParser.parse!(args, strict: [scopes: :string, expires_in_days: :integer])

    Mix.Task.run("app.config")

    unless Application.get_env(:dwarpal, :repo),
      do: Mix.raise("config :dwarpal, :repo is not set")

    Mix.Task.run("app.start")

    case argv do
      ["create", name] -> create(name, opts)
      ["list"] -> list()
      ["revoke", id] -> revoke(id)
      other -> Mix.raise("unknown arguments #{inspect(other)}.\n\n#{@usage}")
    end
  end

  defp create(name, opts) do
    unless Dwarpal.ServiceTokens.enabled?() do
      Mix.raise(
        "service tokens are off. Set token_signing_secret and turn on " <>
          "service_tokens.enabled (mix dwarpal.settings set service_tokens.enabled true)."
      )
    end

    attrs =
      %{}
      |> put_scopes(opts[:scopes])
      |> put_days(opts[:expires_in_days])

    case Dwarpal.ServiceTokens.create_token(name, attrs) do
      {:ok, {token, raw}} ->
        Mix.shell().info("""
        Created service token "#{token.name}" (#{token.id}).
        #{expiry_line(token)}

        Copy this value now — it is shown only once:

          #{raw}
        """)

      {:error, changeset} ->
        Mix.raise("could not create the token: #{errors(changeset)}")
    end
  end

  defp list do
    case Dwarpal.ServiceTokens.list_tokens() do
      [] ->
        Mix.shell().info("No service tokens.")

      tokens ->
        width = Enum.reduce(tokens, 4, fn t, acc -> max(acc, String.length(t.name)) end)

        Mix.shell().info(
          Enum.map_join(tokens, "\n", fn t ->
            "  #{String.pad_trailing(t.name, width)}  #{t.id}  #{expiry_line(t)}"
          end)
        )
    end
  end

  defp revoke(id) do
    case Dwarpal.ServiceTokens.revoke_token(id) do
      {:ok, token} -> Mix.shell().info(~s|Revoked service token "#{token.name}" (#{token.id}).|)
      :error -> Mix.raise("no service token with id #{inspect(id)}")
    end
  end

  defp put_scopes(attrs, nil), do: attrs

  defp put_scopes(attrs, raw) do
    scopes = raw |> String.split(",", trim: true) |> Enum.map(&String.trim/1)
    Map.put(attrs, :scopes, scopes)
  end

  defp put_days(attrs, nil), do: attrs
  defp put_days(attrs, days), do: Map.put(attrs, :expires_in_days, days)

  defp expiry_line(%{expires_at: nil}), do: "Never expires."
  defp expiry_line(%{expires_at: at}), do: "Expires #{DateTime.to_iso8601(at)}."

  defp errors(changeset) do
    Enum.map_join(changeset.errors, "; ", fn {field, {msg, _}} -> "#{field} #{msg}" end)
  end
end
