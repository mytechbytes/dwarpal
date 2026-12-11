defmodule Dwarpal.Storage.S3.SignerTest do
  use ExUnit.Case, async: true

  alias Dwarpal.Storage.S3.Signer

  # The example credentials and requests from AWS's published Signature
  # Version 4 documentation for S3. A wrong step gives a different signature.
  @creds %{
    access_key_id: "AKIAIOSFODNN7EXAMPLE",
    secret_access_key: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"
  }
  @time ~U[2013-05-24 00:00:00Z]

  test "presign/6 matches AWS's presigned URL example" do
    url =
      Signer.presign(
        "GET",
        "https://examplebucket.s3.amazonaws.com/test.txt",
        @creds,
        "us-east-1",
        86_400,
        @time
      )

    assert url =~
             "X-Amz-Signature=aeeed9bbccd4d02ee5c0109b86d86835f995330da4c265957d157751f604d404"

    assert url =~
             "X-Amz-Credential=AKIAIOSFODNN7EXAMPLE%2F20130524%2Fus-east-1%2Fs3%2Faws4_request"

    assert url =~ "X-Amz-Expires=86400"
    assert url =~ "X-Amz-SignedHeaders=host"
  end

  test "sign_headers/7 matches AWS's GET Object example" do
    headers =
      Signer.sign_headers(
        "GET",
        "https://examplebucket.s3.amazonaws.com/test.txt",
        [{"Range", "bytes=0-9"}],
        "",
        @creds,
        "us-east-1",
        @time
      )

    {"authorization", authorization} = List.keyfind(headers, "authorization", 0)

    assert authorization ==
             "AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request, " <>
               "SignedHeaders=host;range;x-amz-content-sha256;x-amz-date, " <>
               "Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41"

    assert List.keyfind(headers, "x-amz-date", 0) == {"x-amz-date", "20130524T000000Z"}
  end

  test "sign_headers/7 matches AWS's PUT Object example" do
    headers =
      Signer.sign_headers(
        "PUT",
        "https://examplebucket.s3.amazonaws.com/test%24file.text",
        [
          {"Date", "Fri, 24 May 2013 00:00:00 GMT"},
          {"x-amz-storage-class", "REDUCED_REDUNDANCY"}
        ],
        "Welcome to Amazon S3.",
        @creds,
        "us-east-1",
        @time
      )

    {"authorization", authorization} = List.keyfind(headers, "authorization", 0)

    assert authorization =~
             "Signature=98ad721746da40c64f1a55b78f14c238d841ea1380cd77a1b5971af0ece108bd"
  end

  test "a non-default port is part of the signed host" do
    headers =
      Signer.sign_headers("GET", "http://localhost:9000/b/k", [], "", @creds, "us-east-1", @time)

    assert List.keyfind(headers, "host", 0) == {"host", "localhost:9000"}

    headers =
      Signer.sign_headers("GET", "http://localhost/b/k", [], "", @creds, "us-east-1", @time)

    assert List.keyfind(headers, "host", 0) == {"host", "localhost"}
  end

  test "sha256/1" do
    assert Signer.sha256("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
  end
end
