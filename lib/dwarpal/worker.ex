if Code.ensure_loaded?(Oban) do
  defmodule Dwarpal.Worker do
    @moduledoc """
    Oban workers that run inside a workspace (WS-13). Needs `:oban` in the host
    app's deps; Dwarpal does not require it.

        defmodule MyApp.Jobs.CloseInvoices do
          use Dwarpal.Worker, queue: :default

          @impl Dwarpal.Worker
          def perform_in_workspace(scope, args, _job) do
            Invoice |> Dwarpal.Query.scoped(scope) |> Repo.all() |> close_all(args)
            :ok
          end
        end

        MyApp.Jobs.CloseInvoices
        |> Dwarpal.Worker.new_job(scope, %{"month" => "2026-12"})
        |> Oban.insert()

    The workspace id travels in the job's args. When the job runs, the worker
    loads the workspace, builds a scope for it and runs `perform_in_workspace/3`
    inside `Dwarpal.Tenant.transaction/2`, so the same row-level security as for
    a request applies.

    If `perform_in_workspace/3` returns `{:error, _}` or `{:cancel, _}`, its
    database changes are rolled back.

    The scope has the workspace but no user and no permissions: a job acts for
    the workspace, not for whoever queued it.

    A job with no workspace id, or for a workspace that no longer exists, is
    cancelled instead of retried.
    """

    alias Dwarpal.{Scope, Tenant, Workspaces}

    @doc "Called inside the workspace. `args` do not include the workspace id."
    @callback perform_in_workspace(Scope.t(), args :: map(), Oban.Job.t()) ::
                Oban.Worker.result()

    defmacro __using__(opts) do
      quote do
        use Oban.Worker, unquote(opts)
        @behaviour Dwarpal.Worker

        @impl Oban.Worker
        def perform(%Oban.Job{} = job), do: Dwarpal.Worker.run(__MODULE__, job)
      end
    end

    @doc """
    Builds a job for `worker` in the scope's workspace (or the workspace with
    the given id). Insert it with `Oban.insert/2`. Args are stored with string
    keys, as Oban does.
    """
    @spec new_job(module(), Scope.t() | Ecto.UUID.t(), map(), keyword()) :: Ecto.Changeset.t()
    def new_job(worker, scope_or_id, args \\ %{}, opts \\ []) do
      id = workspace_id!(scope_or_id)
      args = args |> Map.new(fn {key, value} -> {to_string(key), value} end)
      worker.new(Map.put(args, "workspace_id", id), opts)
    end

    defp workspace_id!(%Scope{} = scope), do: Dwarpal.Query.workspace_id!(scope)
    defp workspace_id!(id) when is_binary(id), do: id

    @doc false
    def run(worker, %Oban.Job{args: args} = job) do
      case Map.pop(args, "workspace_id") do
        {nil, _} -> {:cancel, "job has no workspace_id"}
        {id, rest} -> run_in_workspace(worker, Workspaces.get_workspace(id), rest, job)
      end
    end

    defp run_in_workspace(_worker, nil, _args, _job), do: {:cancel, "workspace not found"}

    defp run_in_workspace(worker, workspace, args, job) do
      {:ok, apps} =
        Tenant.transaction(workspace.id, fn -> Dwarpal.Apps.load_enabled(workspace.id) end)

      scope = Scope.new(workspace: workspace, apps: apps)

      repo = Dwarpal.Config.get(:repo)

      # A job that fails or is cancelled leaves nothing half-written.
      transaction =
        Tenant.transaction(scope, fn ->
          case worker.perform_in_workspace(scope, args, job) do
            {tag, _} = failure when tag in [:error, :cancel] -> repo.rollback(failure)
            other -> other
          end
        end)

      case transaction do
        {:ok, result} -> result
        {:error, failure} -> failure
      end
    end
  end
end
