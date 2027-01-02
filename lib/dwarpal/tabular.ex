defmodule Dwarpal.Tabular do
  @moduledoc """
  Writes a list of rows as a CSV, Excel (`.xlsx`), text or PDF file, and reads
  CSV and Excel files back. The screens' export and import use it.

  PDF needs the optional `typst` package:

      {:typst, "~> 0.6"}

  Without it `pdf?/0` is false and the screens do not offer PDF. Typst draws the
  text with the fonts of the server, so a server that prints Hindi needs a
  Devanagari font, such as Noto Sans Devanagari. Point at a folder of fonts with:

      config :dwarpal, Dwarpal.Tabular, font_paths: ["/app/fonts"]
  """

  @max_file_bytes 2_000_000
  @max_unpacked_bytes 20_000_000
  @max_rows 5_000
  @max_columns 100

  @typedoc "A file format."
  @type format :: :csv | :xlsx | :pdf | :txt

  @doc "The largest file `read/2` accepts, in bytes."
  @spec max_file_bytes() :: pos_integer()
  def max_file_bytes, do: @max_file_bytes

  @doc "True when PDF files can be made, which needs the optional `typst` package."
  @spec pdf?() :: boolean()
  def pdf?, do: Code.ensure_loaded?(Typst)

  @doc "The content type of a file of the given format."
  @spec content_type(format()) :: String.t()
  def content_type(:csv), do: "text/csv; charset=utf-8"
  def content_type(:txt), do: "text/plain; charset=utf-8"
  def content_type(:pdf), do: "application/pdf"

  def content_type(:xlsx),
    do: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"

  @doc """
  The file for `headers` and `rows`, as `{:ok, binary}`. `title` heads a PDF and
  names the sheet of an Excel file.
  """
  @spec write(format(), String.t(), [String.t()], [[term()]]) ::
          {:ok, binary()} | {:error, term()}
  def write(format, title, headers, rows) do
    rows = Enum.map(rows, fn row -> Enum.map(row, &text/1) end)
    headers = Enum.map(headers, &text/1)

    case format do
      :csv -> {:ok, csv(headers, rows)}
      :txt -> {:ok, txt(headers, rows)}
      :xlsx -> xlsx(title, [headers | rows])
      :pdf -> pdf(title, headers, rows)
    end
  end

  defp text(nil), do: ""
  defp text(%DateTime{} = at), do: DateTime.to_iso8601(at)
  defp text(value) when is_binary(value), do: clean(value)
  defp text(value) when is_list(value), do: value |> Enum.join("; ") |> clean()
  defp text(value), do: value |> to_string() |> clean()

  # Characters XML (and so Excel) cannot hold.
  defp clean(value) do
    value = if String.valid?(value), do: value, else: inspect(value)

    String.replace(
      value,
      ~r/[^\x{9}\x{A}\x{D}\x{20}-\x{D7FF}\x{E000}-\x{FFFD}\x{10000}-\x{10FFFF}]/u,
      ""
    )
  end

  ## CSV

  # The byte order mark makes Excel read the file as UTF-8.
  defp csv(headers, rows) do
    lines = Enum.map([headers | rows], fn row -> Enum.map_join(row, ",", &csv_field/1) end)
    IO.iodata_to_binary([<<0xEF, 0xBB, 0xBF>>, Enum.intersperse(lines, "\r\n"), "\r\n"])
  end

  defp csv_field(value) do
    value = defuse(value)

    if String.contains?(value, [",", "\"", "\n", "\r"]),
      do: ~s("#{String.replace(value, "\"", "\"\"")}"),
      else: value
  end

  # A spreadsheet runs a cell that starts like a formula; the quote makes it text.
  defp defuse(<<first, _::binary>> = value) when first in [?=, ?+, ?-, ?@, ?\t, ?\r],
    do: "'" <> value

  defp defuse(value), do: value

  defp undefuse(<<?', first, rest::binary>>) when first in [?=, ?+, ?-, ?@],
    do: <<first, rest::binary>>

  defp undefuse(value), do: value

  ## Text: one line for each row, `name=value` pairs.

  defp txt(headers, rows) do
    Enum.map_join(rows, "", fn row ->
      line =
        headers
        |> Enum.zip(row)
        |> Enum.reject(fn {_header, value} -> value == "" end)
        |> Enum.map_join(" | ", fn {header, value} ->
          "#{header}: #{String.replace(value, ~r/[\r\n]+/, " ")}"
        end)

      line <> "\n"
    end)
  end

  ## PDF

  # The markup is fixed and the values arrive as data (`sys.inputs`), so nothing
  # in a row can run as code.
  @template """
  #let data = json(bytes(sys.inputs.data))
  #set page(paper: "a4", flipped: true, margin: 1.5cm, numbering: "1 / 1")
  #set text(size: 8pt, font: ("Libertinus Serif", "Noto Sans Devanagari", "Noto Serif Devanagari", "Kohinoor Devanagari", "Devanagari Sangam MN", "Nirmala UI"))
  #text(size: 14pt, weight: "bold", data.title)

  #table(
    columns: data.headers.len() * (1fr,),
    stroke: 0.5pt + luma(180),
    table.header(..data.headers.map(h => text(weight: "bold", h))),
    ..data.rows.flatten().map(c => [#c]),
  )
  """

  defp pdf(title, headers, rows) do
    if pdf?() do
      data = Jason.encode!(%{title: title, headers: headers, rows: rows})
      fonts = :dwarpal |> Application.get_env(__MODULE__, []) |> Keyword.get(:font_paths, [])

      apply(Typst, :render_to_pdf, [
        @template,
        [],
        [eex: false, inputs: %{"data" => data}, extra_fonts: fonts, download_packages: false]
      ])
    else
      {:error, :pdf_unavailable}
    end
  end

  ## Excel

  defp xlsx(title, rows) do
    sheet_name =
      title |> String.replace(~r/[\[\]\*\?\/\\:']/, " ") |> String.slice(0, 31) |> escape()

    sheet =
      [
        ~s(<?xml version="1.0" encoding="UTF-8" standalone="yes"?>),
        ~s(<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>),
        rows |> Enum.with_index(1) |> Enum.map(&xlsx_row/1),
        "</sheetData></worksheet>"
      ]

    entries = [
      {"[Content_Types].xml",
       ~s(<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>)},
      {"_rels/.rels",
       ~s(<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>)},
      {"xl/workbook.xml",
       ~s(<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="#{sheet_name}" sheetId="1" r:id="rId1"/></sheets></workbook>)},
      {"xl/_rels/workbook.xml.rels",
       ~s(<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>)},
      {"xl/worksheets/sheet1.xml", IO.iodata_to_binary(sheet)}
    ]

    files = for {name, body} <- entries, do: {String.to_charlist(name), body}

    with {:ok, {_name, binary}} <- :zip.create(~c"export.xlsx", files, [:memory]),
         do: {:ok, binary}
  end

  # Every cell is an inline string, which Excel never runs as a formula.
  defp xlsx_row({cells, number}) do
    [
      ~s(<row r="#{number}">),
      Enum.map(cells, fn cell ->
        [~s(<c t="inlineStr"><is><t xml:space="preserve">), escape(cell), "</t></is></c>"]
      end),
      "</row>"
    ]
  end

  defp escape(value) do
    value
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
  end

  ## Reading

  @doc """
  The rows of a CSV or Excel file (the first sheet), as lists of strings, each
  with its line number: `{:ok, [{1, ["email", "roles"]}, ...]}`. Blank rows are
  left out.

  Errors are `:too_large`, `:too_many_rows` and `:unreadable`.
  """
  @spec read(:csv | :xlsx, binary()) ::
          {:ok, [{pos_integer(), [String.t()]}]}
          | {:error, :too_large | :too_many_rows | :unreadable}
  def read(_format, binary) when byte_size(binary) > @max_file_bytes, do: {:error, :too_large}

  def read(format, binary) do
    rows =
      case format do
        :csv -> read_csv(binary)
        :xlsx -> read_xlsx(binary)
      end

    rows =
      for {line, cells} <- rows,
          cells = Enum.map(cells, &(&1 |> String.trim() |> undefuse())),
          Enum.any?(cells, &(&1 != "")),
          do: {line, cells}

    # The header and the rows under it.
    if length(rows) > @max_rows + 1, do: {:error, :too_many_rows}, else: {:ok, rows}
  catch
    :throw, reason when reason in [:too_large, :too_many_rows] -> {:error, reason}
    _kind, _reason -> {:error, :unreadable}
  end

  defp read_csv(<<0xEF, 0xBB, 0xBF, rest::binary>>), do: read_csv(rest)

  defp read_csv(binary) do
    true = String.valid?(binary)
    parse_csv(binary, [], [], [], 1, 1, false)
  end

  # parse_csv(rest, field, cells, rows, line, row_line, quoted?)
  defp parse_csv(<<"\"\"", rest::binary>>, field, cells, rows, line, start, true),
    do: parse_csv(rest, [field, "\""], cells, rows, line, start, true)

  defp parse_csv(<<"\"", rest::binary>>, field, cells, rows, line, start, true),
    do: parse_csv(rest, field, cells, rows, line, start, false)

  defp parse_csv(<<"\"", rest::binary>>, [], cells, rows, line, start, false),
    do: parse_csv(rest, [], cells, rows, line, start, true)

  defp parse_csv(<<",", rest::binary>>, field, cells, rows, line, start, false),
    do: parse_csv(rest, [], [IO.iodata_to_binary(field) | cells], rows, line, start, false)

  defp parse_csv(<<"\r\n", rest::binary>>, field, cells, rows, line, start, false),
    do: end_row(rest, field, cells, rows, line, start)

  defp parse_csv(<<char, rest::binary>>, field, cells, rows, line, start, false)
       when char in [?\n, ?\r],
       do: end_row(rest, field, cells, rows, line, start)

  defp parse_csv(<<char::utf8, rest::binary>>, field, cells, rows, line, start, quoted?) do
    line = if char == ?\n, do: line + 1, else: line
    parse_csv(rest, [field, <<char::utf8>>], cells, rows, line, start, quoted?)
  end

  defp parse_csv("", [], [], rows, _line, _start, false), do: Enum.reverse(rows)

  defp parse_csv("", field, cells, rows, _line, start, false) do
    Enum.reverse([{start, Enum.reverse([IO.iodata_to_binary(field) | cells])} | rows])
  end

  defp end_row(rest, field, cells, rows, line, start) do
    row = {start, Enum.reverse([IO.iodata_to_binary(field) | cells])}
    parse_csv(rest, [], [], [row | rows], line + 1, line + 1, false)
  end

  defp read_xlsx(binary) do
    parts = unzip(binary)
    shared = shared_strings(parts["xl/sharedStrings.xml"])
    sheet_rows(Map.fetch!(parts, first_sheet(parts)), shared)
  end

  # Reads only the parts needed, and stops once they unpack to more than the
  # cap, whatever sizes the archive claims.
  defp unzip(binary) do
    {:ok, [_comment | files]} = :zip.list_dir(binary)

    {parts, _left} =
      Enum.reduce(files, {%{}, @max_unpacked_bytes}, fn
        {:zip_file, name, _info, _comment, offset, compressed}, {parts, left} ->
          name = List.to_string(name)

          if String.starts_with?(name, "xl/") and String.ends_with?(name, [".xml", ".rels"]) do
            part = unpack(binary, offset, compressed, left)
            {Map.put(parts, name, part), left - byte_size(part)}
          else
            {parts, left}
          end
      end)

    parts
  end

  defp unpack(binary, offset, compressed, limit) do
    <<_::binary-size(^offset), "PK", 3, 4, _::binary-size(4), method::little-16,
      _::binary-size(16), name_length::little-16, extra_length::little-16, rest::binary>> = binary

    skip = name_length + extra_length
    <<_::binary-size(^skip), data::binary-size(^compressed), _::binary>> = rest

    case method do
      0 when byte_size(data) <= limit -> data
      0 -> throw(:too_large)
      8 -> inflate(data, limit)
    end
  end

  defp inflate(data, limit) do
    stream = :zlib.open()

    try do
      :ok = :zlib.inflateInit(stream, -15)
      inflate(stream, :zlib.safeInflate(stream, data), [], limit)
    after
      :zlib.close(stream)
    end
  end

  defp inflate(stream, {status, output}, acc, left) do
    left = left - IO.iodata_length(output)
    if left < 0, do: throw(:too_large)
    acc = [acc, output]

    case status do
      :finished -> IO.iodata_to_binary(acc)
      :continue -> inflate(stream, :zlib.safeInflate(stream, []), acc, left)
    end
  end

  # A document type could declare entities that expand without limit.
  defp sax(xml, state, fun) do
    if String.contains?(xml, "<!DOCTYPE"), do: throw(:unreadable_doctype)

    {:ok, state, _rest} =
      :xmerl_sax_parser.stream(xml,
        event_fun: fn event, _location, state -> fun.(event, state) end,
        event_state: state
      )

    state
  end

  defp attribute(attributes, name) do
    Enum.find_value(attributes, fn
      {_uri, _prefix, ^name, value} -> List.to_string(value)
      _ -> nil
    end)
  end

  defp first_sheet(parts) do
    id =
      sax(Map.fetch!(parts, "xl/workbook.xml"), nil, fn
        {:startElement, _, ~c"sheet", _, attributes}, nil -> attribute(attributes, ~c"id")
        _, state -> state
      end)

    target =
      sax(Map.fetch!(parts, "xl/_rels/workbook.xml.rels"), nil, fn
        {:startElement, _, ~c"Relationship", _, attributes}, nil ->
          if attribute(attributes, ~c"Id") == id, do: attribute(attributes, ~c"Target")

        _, state ->
          state
      end)

    case target do
      "/" <> path -> path
      path -> "xl/" <> path
    end
  end

  defp shared_strings(nil), do: %{}

  # `rPh` holds how a word is pronounced, which is not part of the text.
  defp shared_strings(xml) do
    %{items: items} =
      sax(xml, %{items: [], text: [], in_text: false, skip: false}, fn
        {:startElement, _, ~c"si", _, _}, state ->
          %{state | text: []}

        {:startElement, _, ~c"rPh", _, _}, state ->
          %{state | skip: true}

        {:endElement, _, ~c"rPh", _}, state ->
          %{state | skip: false}

        {:startElement, _, ~c"t", _, _}, state ->
          %{state | in_text: not state.skip}

        {:endElement, _, ~c"t", _}, state ->
          %{state | in_text: false}

        {:characters, chars}, %{in_text: true} = state ->
          add_text(state, chars)

        {:ignorableWhitespace, chars}, %{in_text: true} = state ->
          add_text(state, chars)

        {:endElement, _, ~c"si", _}, state ->
          %{state | items: [to_text(state.text) | state.items]}

        _, state ->
          state
      end)

    items |> Enum.reverse() |> Enum.with_index() |> Map.new(fn {text, i} -> {i, text} end)
  end

  defp add_text(state, chars), do: %{state | text: [state.text, chars]}
  defp to_text(chars), do: :unicode.characters_to_binary(chars)

  defp sheet_rows(xml, shared) do
    initial = %{
      rows: [],
      count: 0,
      line: 0,
      cells: %{},
      column: 0,
      type: nil,
      text: [],
      in: false
    }

    %{rows: rows} =
      sax(xml, initial, fn
        {:startElement, _, ~c"row", _, attributes}, state ->
          line =
            case attribute(attributes, ~c"r") do
              nil -> state.line + 1
              value -> String.to_integer(value)
            end

          %{state | line: line, cells: %{}, column: 0}

        {:startElement, _, ~c"c", _, attributes}, state ->
          column =
            case attribute(attributes, ~c"r") do
              nil -> state.column + 1
              reference -> column_number(reference)
            end

          if column > @max_columns, do: throw(:too_large)
          %{state | column: column, type: attribute(attributes, ~c"t"), text: []}

        {:startElement, _, name, _, _}, state when name in [~c"v", ~c"t"] ->
          %{state | in: true}

        {:endElement, _, name, _}, state when name in [~c"v", ~c"t"] ->
          %{state | in: false}

        {:characters, chars}, %{in: true} = state ->
          add_text(state, chars)

        {:ignorableWhitespace, chars}, %{in: true} = state ->
          add_text(state, chars)

        {:endElement, _, ~c"c", _}, state ->
          value = cell_value(state.type, to_text(state.text), shared)
          %{state | cells: Map.put(state.cells, state.column, value)}

        {:endElement, _, ~c"row", _}, state ->
          if state.count > @max_rows + 100, do: throw(:too_many_rows)
          last = state.cells |> Map.keys() |> Enum.max(fn -> 0 end)
          cells = for i <- 1..last//1, do: Map.get(state.cells, i, "")
          %{state | rows: [{state.line, cells} | state.rows], count: state.count + 1}

        _, state ->
          state
      end)

    Enum.reverse(rows)
  end

  defp cell_value("s", index, shared), do: Map.get(shared, String.to_integer(index), "")
  defp cell_value("b", "1", _shared), do: "true"
  defp cell_value("b", _, _shared), do: "false"
  defp cell_value(_type, value, _shared), do: value

  defp column_number(reference) do
    reference
    |> String.to_charlist()
    |> Enum.take_while(&(&1 in ?A..?Z))
    |> Enum.reduce(0, fn char, sum -> sum * 26 + char - ?A + 1 end)
  end
end
