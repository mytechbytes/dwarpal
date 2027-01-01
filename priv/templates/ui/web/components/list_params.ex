defmodule @@WEB_MODULE@@.ListParams do
  @moduledoc """
  Helpers for list screens whose filters and page live in the address, so a
  filtered list can be shared and the back button works.
  """

  @doc "The page number in `params`, `1` when it is missing or not a number."
  def page(params) do
    case Integer.parse(to_string(params["page"] || "1")) do
      {n, ""} when n > 0 -> n
      _ -> 1
    end
  end

  @doc "A value that may come as one string or a list, as a list without blanks."
  def list(value), do: value |> List.wrap() |> Enum.reject(&(&1 in [nil, ""]))

  @doc """
  One page of `rows`, with the numbers a footer shows: `:rows`, `:page` (kept
  within range), `:total`, `:total_pages`, `:from` and `:to`.
  """
  def paginate(rows, page, per_page) do
    info = window(length(rows), page, per_page)
    Map.put(info, :rows, rows |> Enum.drop(info.offset) |> Enum.take(per_page))
  end

  @doc """
  The numbers of one page when the rows come from the database a page at a
  time: `:page` (kept within range), `:total`, `:total_pages`, `:from`, `:to`
  and `:offset`, the number of rows to skip. Put the page's rows under `:rows`
  and pass the map to `list_footer`.
  """
  def window(total, page, per_page) do
    total_pages = max(ceil(total / per_page), 1)
    page = min(max(page, 1), total_pages)

    %{
      page: page,
      total: total,
      total_pages: total_pages,
      from: if(total == 0, do: 0, else: (page - 1) * per_page + 1),
      to: min(page * per_page, total),
      offset: (page - 1) * per_page
    }
  end

  @doc """
  `base` with the non-blank entries of `query` as its query string. A page of
  `1` is left out.
  """
  def path(base, query) do
    query =
      query
      |> Enum.reject(fn {key, value} ->
        value in [nil, "", []] or (to_string(key) == "page" and value == 1)
      end)
      |> Map.new(fn {key, value} -> {to_string(key), value} end)

    if query == %{}, do: base, else: base <> "?" <> Plug.Conn.Query.encode(query)
  end

  @doc """
  The search, filters and page of a list, read from the address. `defs` names
  each filter and the values it accepts, `%{"status" => ~w(on off)}`; anything
  else in the address is dropped.
  """
  def parse(params, defs) do
    %{
      q: params["q"] |> to_string() |> String.trim(),
      filters:
        Map.new(defs, fn {key, allowed} ->
          {key, params[key] |> list() |> Enum.filter(&(&1 in allowed))}
        end),
      page: page(params),
      sort: sort(params)
    }
  end

  @doc """
  The column a list is sorted by, read from the address: `"name"`, `"-name"`
  for the other way round, or `nil` for the list's own order.
  """
  def sort(%{"sort" => sort}) when is_binary(sort) and sort != "", do: sort
  def sort(_params), do: nil

  @doc "The order a click on the `key` heading leads to."
  def next_sort(key, key), do: "-" <> key
  def next_sort(_current, key), do: key

  @doc """
  `rows` in the order `sort` names, with `keys` giving each sortable column's
  value, `%{"name" => & &1.name}`. Rows without a value come last either way.
  An order that names no column leaves the rows as they are.
  """
  def sort_rows(rows, sort, keys) do
    {direction, key} =
      case sort do
        "-" <> key -> {:desc, key}
        key -> {:asc, key}
      end

    case Map.fetch(keys, key) do
      {:ok, value} ->
        {with_value, blank} = Enum.split_with(rows, &(value.(&1) not in [nil, ""]))
        Enum.sort_by(with_value, &comparable(value.(&1)), direction) ++ blank

      :error ->
        rows
    end
  end

  defp comparable(%Decimal{} = value), do: Decimal.to_float(value)
  defp comparable(%DateTime{} = value), do: DateTime.to_unix(value, :microsecond)
  defp comparable(%NaiveDateTime{} = value), do: NaiveDateTime.to_iso8601(value)
  defp comparable(%Date{} = value), do: Date.to_iso8601(value)
  defp comparable(value) when is_binary(value), do: String.downcase(value)
  defp comparable(value), do: value

  @doc "The query for the address of `state` (from `parse/2`), on `page`."
  def query(%{q: q, filters: filters} = state, page \\ 1) do
    query = Map.merge(filters, %{"q" => q, "page" => page})
    if state[:sort], do: Map.put(query, "sort", state.sort), else: query
  end

  @doc "How many filter values are in force, not counting the search."
  def count(%{filters: filters}), do: filters |> Map.values() |> List.flatten() |> length()

  @doc "True when there is a search or a filter."
  def active?(%{q: q} = state), do: q != "" or count(state) > 0

  @doc """
  The query a list moves to after one of its toolbar events: `:search`,
  `:apply` (the filters drawer), `:remove` or `:clear` (a chip).
  """
  def next_query(state, :search, %{"q" => q}), do: query(%{state | q: String.trim(q)})

  def next_query(state, :apply, params) do
    filters = Map.new(state.filters, fn {key, _} -> {key, list(params[key])} end)
    query(%{state | filters: filters})
  end

  def next_query(state, :remove, %{"field" => "q"}), do: query(%{state | q: ""})

  def next_query(state, :remove, %{"field" => field, "value" => value}),
    do: query(%{state | filters: Map.update!(state.filters, field, &List.delete(&1, value))})

  def next_query(state, :clear, %{"field" => "q"}), do: query(%{state | q: ""})

  def next_query(state, :clear, %{"field" => field}),
    do: query(%{state | filters: Map.put(state.filters, field, [])})
end
