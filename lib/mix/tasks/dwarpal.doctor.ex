defmodule Mix.Tasks.Dwarpal.Doctor do
  @shortdoc "Checks the database role, row security, keys and client address"

  @moduledoc """
  Checks your app for the mistakes that go unnoticed. See `Dwarpal.Doctor`.

      mix dwarpal.doctor
      MIX_ENV=prod mix dwarpal.doctor

  Nothing is changed. It ends with an error when a check fails, so it can run
  in a deployment; warnings do not fail it. Run it with the settings you mean
  to check: a development database usually connects as a superuser, which
  row-level security does not hold.
  """
  use Mix.Task

  @impl Mix.Task
  def run(args) do
    {_opts, _argv} = OptionParser.parse!(args, strict: [])
    Mix.Task.run("app.start")
    # The queries it makes would bury the answers in a development log.
    Logger.configure(level: :error)

    findings = Dwarpal.Doctor.run()

    for {check, status, message} <- findings do
      Mix.shell().info("#{String.pad_trailing("[#{status}]", 10)} #{check}: #{message}")
    end

    case Enum.count(findings, &match?({_, :error, _}, &1)) do
      0 -> :ok
      n -> Mix.raise("#{n} check(s) failed")
    end
  end
end
