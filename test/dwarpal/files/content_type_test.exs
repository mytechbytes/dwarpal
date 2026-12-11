defmodule Dwarpal.Files.ContentTypeTest do
  use ExUnit.Case, async: true

  alias Dwarpal.Files.ContentType

  @png <<0x89, "PNG\r\n", 0x1A, "\n", 0, 0, 0, 13>>
  @jpeg <<0xFF, 0xD8, 0xFF, 0xE0, 0, 16>>
  @webp <<"RIFF", 1, 2, 3, 4, "WEBPVP8 ">>
  @zip <<"PK", 3, 4, 20, 0>>

  test "normalize/1" do
    assert ContentType.normalize("Image/PNG; charset=binary") == "image/png"
    assert ContentType.normalize("image/jpg") == "image/jpeg"
    assert ContentType.normalize("  ") == nil
    assert ContentType.normalize(nil) == nil
  end

  test "sniff/1 knows common signatures" do
    assert ContentType.sniff(@png) == "image/png"
    assert ContentType.sniff(@jpeg) == "image/jpeg"
    assert ContentType.sniff("GIF87a....") == "image/gif"
    assert ContentType.sniff("GIF89a....") == "image/gif"
    assert ContentType.sniff(@webp) == "image/webp"
    assert ContentType.sniff("%PDF-1.7") == "application/pdf"
    assert ContentType.sniff(@zip) == "application/zip"
    assert ContentType.sniff(<<"PK", 5, 6, 0>>) == "application/zip"
    assert ContentType.sniff("hello") == nil
    assert ContentType.sniff("") == nil
  end

  test "check/2 accepts bytes that match the claimed type" do
    assert ContentType.check("image/png", @png) == :ok
    assert ContentType.check("image/jpeg", @jpeg) == :ok
    assert ContentType.check("application/pdf", "%PDF-1.4") == :ok
    assert ContentType.check("application/zip", @zip) == :ok
  end

  test "check/2 refuses bytes that are another type" do
    assert ContentType.check("image/jpeg", @png) == {:error, :type_mismatch}
    assert ContentType.check("text/plain", @png) == {:error, :type_mismatch}
    assert ContentType.check("application/pdf", @zip) == {:error, :type_mismatch}
  end

  test "check/2 refuses a type that needs a signature when there is none" do
    for type <- ~w(image/png image/jpeg image/gif image/webp application/pdf application/zip) do
      assert ContentType.check(type, "just some text") == {:error, :type_mismatch}
    end
  end

  test "check/2 accepts types with no signature as claimed" do
    assert ContentType.check("text/plain", "hello") == :ok
    assert ContentType.check("text/csv", "a,b\n1,2") == :ok
  end

  test "Office files are ZIP files" do
    docx = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
    assert ContentType.check(docx, @zip) == :ok
    assert ContentType.check(docx, "not a zip") == {:error, :type_mismatch}
    assert ContentType.check(docx, @png) == {:error, :type_mismatch}
  end
end
