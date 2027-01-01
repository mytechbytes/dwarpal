defmodule Dwarpal.Web.ListParamsSortTest do
  use ExUnit.Case, async: true

  alias Dwarpal.Web.ListParams

  @rows [
    %{name: "beta", used: ~U[2026-05-01 00:00:00Z]},
    %{name: "Alpha", used: nil},
    %{name: "gamma", used: ~U[2026-07-01 00:00:00Z]}
  ]
  @keys %{"name" => &__MODULE__.name/1, "used" => &__MODULE__.used/1}

  def name(row), do: row.name
  def used(row), do: row.used

  defp names(sort), do: @rows |> ListParams.sort_rows(sort, @keys) |> Enum.map(& &1.name)

  test "sorts by a column either way, with empty values last" do
    assert names("name") == ["Alpha", "beta", "gamma"]
    assert names("-name") == ["gamma", "beta", "Alpha"]
    assert names("used") == ["beta", "gamma", "Alpha"]
    assert names("-used") == ["gamma", "beta", "Alpha"]
  end

  test "an unknown or missing order leaves the rows as they are" do
    assert names(nil) == ["beta", "Alpha", "gamma"]
    assert names("nonsense") == ["beta", "Alpha", "gamma"]
  end

  test "the order lives in the address beside the search and the page" do
    state = ListParams.parse(%{"q" => "a", "sort" => "-name"}, %{})
    assert ListParams.query(state) == %{"q" => "a", "page" => 1, "sort" => "-name"}
    assert ListParams.next_sort(nil, "name") == "name"
    assert ListParams.next_sort("name", "name") == "-name"
    assert ListParams.next_sort("-name", "name") == "name"
  end

  test "a database order takes only the columns allowed" do
    assert Dwarpal.Query.order("-name", ~w(name)) == [desc: :name, desc: :id]
    assert Dwarpal.Query.order("password", ~w(name)) == [desc: :inserted_at, desc: :id]
    assert Dwarpal.Query.order(nil, ~w(name)) == [desc: :inserted_at, desc: :id]
  end
end
