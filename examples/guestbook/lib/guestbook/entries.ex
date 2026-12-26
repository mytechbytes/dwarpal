defmodule Guestbook.Entries do
  @moduledoc """
  With `tenancy: :none` there are no workspaces: a row belongs to a user, and
  the scope says who is asking.
  """
  import Ecto.Query

  alias Guestbook.Entries.Entry
  alias Guestbook.Repo

  def list_entries do
    Repo.all(from e in Entry, order_by: [desc: e.inserted_at], preload: :user, limit: 100)
  end

  def change_entry(attrs \\ %{}), do: Entry.changeset(%Entry{}, attrs)

  def create_entry(%{user: %{id: user_id}}, attrs),
    do: %Entry{user_id: user_id} |> Entry.changeset(attrs) |> Repo.insert()

  @doc "Removes one of the signed-in user's own entries."
  def delete_entry(%{user: %{id: user_id}}, id) do
    Repo.delete_all(from e in Entry, where: e.id == ^id and e.user_id == ^user_id)
    :ok
  end
end
