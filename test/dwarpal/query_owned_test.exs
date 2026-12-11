defmodule Dwarpal.QueryOwnedTest do
  use ExUnit.Case, async: true

  import Ecto.Query

  alias Dwarpal.{MissingScopeError, Query, Scope}

  defmodule Note do
    use Ecto.Schema

    schema "notes" do
      field :body, :string
      field :user_id, :binary_id
      field :author_id, :binary_id
    end
  end

  @id "6f1c9a52-33b6-4cc4-9a0e-0d4b1b7c9a11"
  @scope Scope.new(user: %{id: @id})

  describe "owned/3" do
    test "filters by user_id" do
      query = Query.owned(Note, @scope)
      assert inspect(query) =~ "n0.user_id == ^"
      assert query.wheres |> hd() |> Map.fetch!(:params) == [{@id, {0, :user_id}}]
    end

    test "composes with other conditions" do
      query = Note |> where([n], n.body == "x") |> Query.owned(@scope)
      assert length(query.wheres) == 2
    end

    test "takes another column" do
      query = Query.owned(Note, @scope, column: :author_id)
      assert inspect(query) =~ "n0.author_id == ^"
    end

    test "raises without a signed-in user" do
      for scope <- [Scope.new(), Scope.new(workspace: %{id: @id}), nil, :nope] do
        assert_raise MissingScopeError, ~r/signed-in user/, fn -> Query.owned(Note, scope) end
      end
    end
  end

  describe "user_id!/1" do
    test "returns the id, or raises" do
      assert Query.user_id!(@scope) == @id
      assert_raise MissingScopeError, fn -> Query.user_id!(Scope.new()) end
      assert_raise MissingScopeError, fn -> Query.user_id!(Scope.new(user: %{id: nil})) end
    end
  end

  describe "put_owner/3" do
    test "sets the owner on a struct" do
      assert %Note{user_id: @id} = Query.put_owner(%Note{user_id: "other"}, @scope)
    end

    test "forces the owner on a changeset, whatever the form sent" do
      changeset = Ecto.Changeset.cast(%Note{}, %{user_id: "other", body: "x"}, [:user_id, :body])
      changeset = Query.put_owner(changeset, @scope)
      assert Ecto.Changeset.get_change(changeset, :user_id) == @id
    end

    test "replaces the owner in a map, keeping the key style" do
      assert Query.put_owner(%{body: "x", user_id: "other"}, @scope) == %{body: "x", user_id: @id}

      assert Query.put_owner(%{"body" => "x", "user_id" => "other"}, @scope) ==
               %{"body" => "x", "user_id" => @id}

      assert Query.put_owner(%{"body" => "x", user_id: "other"}, @scope) ==
               %{"body" => "x", "user_id" => @id}
    end

    test "takes another column" do
      assert %Note{author_id: @id} = Query.put_owner(%Note{}, @scope, column: :author_id)
    end

    test "raises without a signed-in user" do
      assert_raise MissingScopeError, fn -> Query.put_owner(%Note{}, Scope.new()) end
      assert_raise MissingScopeError, fn -> Query.put_owner(%{}, Scope.new()) end
    end
  end
end
