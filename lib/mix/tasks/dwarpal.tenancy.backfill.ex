defmodule Mix.Tasks.Dwarpal.Tenancy.Backfill do
  @shortdoc "Gives every existing user a personal workspace"

  @moduledoc """
  Gives every user who has none a personal workspace. Run it once after you
  turn workspaces on in an app that already had users, with `tenancy: :personal`
  or `:workspaces` and `workspace: [personal_workspace: true]`.

      mix dwarpal.tenancy.backfill
      mix dwarpal.tenancy.backfill --dry-run

  Only users with a verified email get one. It is safe to run again: users who
  have a workspace are left alone. The `workspace_created` callback runs for each
  workspace made.

  ## Options

    * `--dry-run` - say how many would be made, and make none.
    * `--batch-size` - users read at a time (default 200).

  Next, move your own tables from a user to a workspace with
  `Dwarpal.Migration.adopt_table/2`.
  """
  use Mix.Task

  @impl Mix.Task
  def run(args) do
    {opts, _argv} =
      OptionParser.parse!(args, strict: [dry_run: :boolean, batch_size: :integer])

    Mix.Task.run("app.start")

    result =
      try do
        Dwarpal.Workspaces.backfill_personal_workspaces(
          dry_run: Keyword.get(opts, :dry_run, false),
          batch_size: Keyword.get(opts, :batch_size, 200)
        )
      rescue
        error in Dwarpal.TenancyError -> Mix.raise(Exception.message(error))
      end

    verb = if opts[:dry_run], do: "would be made", else: "made"

    Mix.shell().info("""
    Personal workspaces #{verb}: #{result.created}
    Already had one:           #{result.existing}
    Email not verified:        #{result.unconfirmed}
    Failed:                    #{result.failed}
    """)

    if result.failed > 0 do
      Mix.raise("#{result.failed} workspace(s) could not be made; run it again to retry them.")
    end
  end
end
