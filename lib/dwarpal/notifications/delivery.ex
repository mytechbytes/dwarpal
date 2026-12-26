defmodule Dwarpal.Notifications.Delivery do
  @moduledoc false
  # What happens once a notification is committed: open pages are told, and the
  # email goes out. With Oban the email job is written with the row, so it is
  # sent exactly when the row is committed.

  import Ecto.Query

  require Logger

  alias Dwarpal.Accounts.{User, UserNotifier}
  alias Dwarpal.Notifications.Notification
  alias Dwarpal.Tenant

  # How long to wait for the caller's transaction to commit, in all about a
  # minute. A row that never appears was rolled back.
  @waits [0, 20, 50, 100, 200, 500, 1_000, 2_000, 5_000, 10_000, 20_000, 30_000]

  defp repo, do: Dwarpal.Config.get(:repo)

  @doc """
  Writes the email jobs with the rows when Oban is running, and returns the ids
  still to be emailed here.
  """
  if Code.ensure_loaded?(Oban) do
    def queue(ids) do
      name = Dwarpal.Config.get([:notifications, :oban])

      if Oban.whereis(name) do
        Enum.each(ids, fn id ->
          {:ok, _} = Oban.insert(name, Dwarpal.Notifications.EmailWorker.new(%{id: id}))
        end)

        []
      else
        ids
      end
    end
  else
    def queue(ids), do: ids
  end

  @doc "Runs `after_commit/2` now, or in the background while a transaction is open."
  def deliver(rows, email_ids, in_transaction?) do
    if in_transaction? do
      Task.Supervisor.start_child(Dwarpal.NotificationSupervisor, fn ->
        wait(rows, email_ids, @waits)
      end)
    else
      after_commit(rows, email_ids)
      |> case do
        [] ->
          :ok

        ids ->
          Task.Supervisor.start_child(Dwarpal.NotificationSupervisor, fn ->
            Enum.each(ids, &email/1)
          end)
      end
    end

    :ok
  end

  defp wait(_rows, _email_ids, []), do: :ok

  defp wait([first | _] = rows, email_ids, [pause | rest]) do
    Process.sleep(pause)

    if Tenant.system(fn -> repo().exists?(where(Notification, id: ^first.id)) end) do
      rows |> after_commit(email_ids) |> Enum.each(&email/1)
    else
      wait(rows, email_ids, rest)
    end
  end

  # Tells open pages, and returns the ids still to be emailed here.
  defp after_commit(rows, email_ids) do
    rows |> Enum.map(& &1.user_id) |> Enum.uniq() |> Enum.each(&Dwarpal.Notifications.broadcast/1)
    email_ids
  end

  @doc "Sends the email of one notification. Returns `:ok` or `{:error, reason}`."
  def email(id) do
    with %Notification{user: %User{} = user} = note <-
           Tenant.system(fn ->
             Notification |> where(id: ^id) |> preload(:user) |> repo().one()
           end),
         {:error, reason} <- UserNotifier.deliver_notification(user, note) do
      Logger.error("Dwarpal could not send a notification email: #{inspect(reason)}")
      {:error, reason}
    else
      _ -> :ok
    end
  rescue
    error ->
      Logger.error("Dwarpal could not send a notification email: #{Exception.message(error)}")
      {:error, error}
  end
end
