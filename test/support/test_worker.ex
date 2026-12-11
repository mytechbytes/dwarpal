defmodule Dwarpal.TestWorker do
  @moduledoc false
  use Dwarpal.Worker, queue: :default

  alias Dwarpal.{TestInvoice, TestRepo}

  # The tests call perform/1 in their own process, so these messages reach them.
  @impl Dwarpal.Worker
  def perform_in_workspace(scope, %{"action" => "count"} = args, job) do
    send(self(), {:ran, scope, args, job})
    send(self(), {:visible_invoices, TestRepo.all(TestInvoice) |> Enum.map(& &1.number)})
    :ok
  end

  def perform_in_workspace(scope, %{"action" => "apps"}, _job) do
    send(self(), {:job_apps, scope.apps})
    :ok
  end

  def perform_in_workspace(scope, %{"action" => "insert"}, _job) do
    TestRepo.insert!(%TestInvoice{number: "from-job", workspace_id: scope.workspace.id})
    :ok
  end

  def perform_in_workspace(scope, %{"action" => "fail"}, _job) do
    TestRepo.insert!(%TestInvoice{number: "half-written", workspace_id: scope.workspace.id})
    {:error, :boom}
  end
end
