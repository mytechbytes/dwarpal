defmodule Dwarpal.TabularTest do
  use ExUnit.Case, async: true

  alias Dwarpal.Tabular

  @headers ["email", "name"]
  @rows [["a@b.com", "Asha, \"the\" lead"], ["=cmd@x.com", "नमस्ते\nदूसरी पंक्ति"]]

  for format <- [:csv, :xlsx] do
    test "#{format} reads back what it wrote" do
      {:ok, binary} = Tabular.write(unquote(format), "List", @headers, @rows)

      assert {:ok, [{1, @headers}, {2, first}, {_, second}]} =
               Tabular.read(unquote(format), binary)

      assert first == Enum.at(@rows, 0)
      assert second == Enum.at(@rows, 1)
    end
  end

  test "a CSV cell that a spreadsheet would run is made text" do
    {:ok, csv} = Tabular.write(:csv, "List", ["a"], [["=1+1"]])
    assert csv =~ "'=1+1"
  end

  test "reads CSV with quotes, CRLF, a byte order mark and blank lines" do
    csv = <<0xEF, 0xBB, 0xBF>> <> "a,b\r\n\r\n\"x,y\",\"q\"\"z\"\r\n"
    assert {:ok, [{1, ["a", "b"]}, {3, ["x,y", "q\"z"]}]} = Tabular.read(:csv, csv)
  end

  test "reads shared strings, numbers and gaps between cells" do
    parts = [
      {~c"xl/workbook.xml",
       ~s(<workbook xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="S" sheetId="1" r:id="rId7"/></sheets></workbook>)},
      {~c"xl/_rels/workbook.xml.rels",
       ~s(<Relationships><Relationship Id="rId7" Target="worksheets/sheet3.xml"/></Relationships>)},
      {~c"xl/sharedStrings.xml",
       ~s(<sst><si><t>email</t></si><si><r><t>ro</t></r><r><t>les</t></r></si></sst>)},
      {~c"xl/worksheets/sheet3.xml",
       ~s(<worksheet><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="C1" t="s"><v>1</v></c></row><row r="4"><c r="B4"><v>12</v></c></row></sheetData></worksheet>)}
    ]

    {:ok, {_, binary}} = :zip.create(~c"x.xlsx", parts, [:memory])

    assert {:ok, [{1, ["email", "", "roles"]}, {4, ["", "12"]}]} = Tabular.read(:xlsx, binary)
  end

  test "refuses what is not a file it can read" do
    assert {:error, :unreadable} = Tabular.read(:xlsx, "not a zip")
    assert {:error, :unreadable} = Tabular.read(:csv, <<255, 254, 0>>)
  end

  test "refuses a document type, which could expand without limit" do
    parts = [
      {~c"xl/workbook.xml", ~s(<!DOCTYPE x [<!ENTITY a "aaaa">]><workbook/>)},
      {~c"xl/_rels/workbook.xml.rels", "<Relationships/>"}
    ]

    {:ok, {_, binary}} = :zip.create(~c"x.xlsx", parts, [:memory])
    assert {:error, :unreadable} = Tabular.read(:xlsx, binary)
  end

  test "limits the size, the unpacked size and the rows" do
    assert {:error, :too_large} =
             Tabular.read(:csv, String.duplicate("a", Tabular.max_file_bytes() + 1))

    bomb = [{~c"xl/workbook.xml", String.duplicate("a", 25_000_000)}]
    {:ok, {_, binary}} = :zip.create(~c"x.xlsx", bomb, [:memory])
    assert byte_size(binary) < Tabular.max_file_bytes()
    assert {:error, :too_large} = Tabular.read(:xlsx, binary)

    assert {:error, :too_many_rows} = Tabular.read(:csv, String.duplicate("a\n", 5_002))
  end

  test "writes text, one line for each row" do
    assert {:ok, "time: now | action: a b\n"} =
             Tabular.write(:txt, "Audit", ["time", "action", "ip"], [["now", "a\nb", nil]])
  end

  test "makes a PDF whose values cannot run as markup" do
    assert Tabular.pdf?()

    assert {:ok, "%PDF" <> _} =
             Tabular.write(:pdf, "सूची", ["a", "b"], [["#panic(\"no\") <%= raise %>", "नमस्ते"]])

    assert {:ok, "%PDF" <> _} = Tabular.write(:pdf, "Empty", ["a"], [])
  end
end
