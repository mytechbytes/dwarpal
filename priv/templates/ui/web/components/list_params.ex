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
    total = length(rows)
    total_pages = max(ceil(total / per_page), 1)
    page = min(max(page, 1), total_pages)

    %{
      rows: rows |> Enum.drop((page - 1) * per_page) |> Enum.take(per_page),
      page: page,
      total: total,
      total_pages: total_pages,
      from: if(total == 0, do: 0, else: (page - 1) * per_page + 1),
      to: min(page * per_page, total)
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
end
