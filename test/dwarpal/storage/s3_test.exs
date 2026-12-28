defmodule Dwarpal.Storage.S3Test do
  use ExUnit.Case, async: false

  import Dwarpal.ConfigHelpers

  alias Dwarpal.Storage.S3

  @stub Dwarpal.S3Stub

  setup do
    put_config(
      storage: [
        adapter: S3,
        s3: [
          bucket: "files",
          region: "ap-hyderabad-1",
          endpoint: "https://ns.compat.objectstorage.ap-hyderabad-1.oraclecloud.com",
          access_key_id: "AKIDEXAMPLE",
          secret_access_key: "secret",
          req_options: [plug: {Req.Test, @stub}]
        ]
      ]
    )

    :ok
  end

  test "put/3 sends a signed PUT with the body and content type" do
    test = self()

    Req.Test.stub(@stub, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:request, conn.method, conn.request_path, conn.req_headers, body})
      Plug.Conn.send_resp(conn, 200, "")
    end)

    assert :ok = S3.put("workspaces/w1/2026/abc", "data", "image/png")

    assert_receive {:request, "PUT", "/files/workspaces/w1/2026/abc", headers, "data"}
    assert {"content-type", "image/png"} in headers
    assert {"x-amz-content-sha256", Dwarpal.Storage.S3.Signer.sha256("data")} in headers

    {"authorization", authorization} = List.keyfind(headers, "authorization", 0)
    assert authorization =~ "Credential=AKIDEXAMPLE/"
    assert authorization =~ "/ap-hyderabad-1/s3/aws4_request"
    assert authorization =~ "SignedHeaders=content-type;host;x-amz-content-sha256;x-amz-date"
  end

  test "read/1 returns the bytes untouched, even when they look like JSON" do
    Req.Test.stub(@stub, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(200, ~s({"a": 1}))
    end)

    assert {:ok, ~s({"a": 1})} = S3.read("k")
  end

  test "read/1 reports a missing object" do
    Req.Test.stub(@stub, &Plug.Conn.send_resp(&1, 404, "<Error/>"))
    assert {:error, :not_found} = S3.read("k")
  end

  test "delete/1 accepts 204 and 404, and reports other failures" do
    Req.Test.stub(@stub, &Plug.Conn.send_resp(&1, 204, ""))
    assert :ok = S3.delete("k")

    Req.Test.stub(@stub, &Plug.Conn.send_resp(&1, 404, ""))
    assert :ok = S3.delete("k")

    Req.Test.stub(@stub, &Plug.Conn.send_resp(&1, 403, ""))
    assert {:error, {:http_status, 403}} = S3.delete("k")
  end

  test "failures are returned, not raised" do
    Req.Test.stub(@stub, &Plug.Conn.send_resp(&1, 500, "oops"))
    assert {:error, {:http_status, 500}} = S3.put("k", "x", "text/plain")
    assert {:error, {:http_status, 500}} = S3.read("k")

    Req.Test.stub(@stub, &Req.Test.transport_error(&1, :econnrefused))
    assert {:error, %Req.TransportError{reason: :econnrefused}} = S3.put("k", "x", "text/plain")
  end

  test "keys with special characters are encoded" do
    test = self()

    Req.Test.stub(@stub, fn conn ->
      send(test, {:path, conn.request_path})
      Plug.Conn.send_resp(conn, 200, "x")
    end)

    {:ok, _} = S3.read("a b/c+d")
    assert_receive {:path, "/files/a%20b/c%2Bd"}
  end

  test "virtual-host style puts the bucket in the host" do
    put_config(storage: [s3: [path_style: false]])
    test = self()

    Req.Test.stub(@stub, fn conn ->
      send(test, {:host, conn.host, conn.request_path})
      Plug.Conn.send_resp(conn, 200, "x")
    end)

    {:ok, _} = S3.read("k/1")
    assert_receive {:host, "files.ns.compat.objectstorage.ap-hyderabad-1.oraclecloud.com", "/k/1"}
  end

  test "without an endpoint it uses AWS for the region" do
    put_config(storage: [s3: [region: "eu-west-1"]])
    drop_s3_keys([:endpoint])
    assert {:ok, url} = S3.signed_url("k")
    assert url =~ "https://s3.eu-west-1.amazonaws.com/files/k?"
  end

  test "signed_url/2 makes a temporary link" do
    assert {:ok, url} = S3.signed_url("workspaces/w1/abc", expires_in: 60)

    uri = URI.parse(url)
    assert uri.host == "ns.compat.objectstorage.ap-hyderabad-1.oraclecloud.com"
    assert uri.path == "/files/workspaces/w1/abc"

    query = URI.decode_query(uri.query)
    assert query["X-Amz-Expires"] == "60"
    assert query["X-Amz-Signature"] =~ ~r/\A[0-9a-f]{64}\z/
    assert query["X-Amz-Credential"] =~ "AKIDEXAMPLE/"

    {:ok, default} = S3.signed_url("workspaces/w1/abc")
    assert URI.decode_query(URI.parse(default).query)["X-Amz-Expires"] == "300"
  end

  test "signed_upload_url/2 makes a temporary link for one PUT" do
    assert {:ok, url} = S3.signed_upload_url("q/abc", expires_in: 900)
    uri = URI.parse(url)
    assert uri.path == "/files/q/abc"
    assert URI.decode_query(uri.query)["X-Amz-Expires"] == "900"

    # The method is signed, so the link for reading is a different one.
    {:ok, get} = S3.signed_url("q/abc", expires_in: 900)

    assert URI.decode_query(URI.parse(get).query)["X-Amz-Signature"] !=
             URI.decode_query(uri.query)["X-Amz-Signature"]
  end

  test "signed_url/2 names the download, keeping quotes out of the header" do
    {:ok, url} = S3.signed_url("k", filename: ~s(café "1".jpg))
    disposition = URI.decode_query(URI.parse(url).query)["response-content-disposition"]

    assert disposition ==
             ~s(attachment; filename="caf_ _1_.jpg"; filename*=UTF-8''caf%C3%A9%20%221%22.jpg)
  end

  test ":bucket picks another bucket" do
    {:ok, url} = S3.signed_url("k", bucket: "restore")
    assert URI.parse(url).path == "/restore/k"

    test = self()

    Req.Test.stub(@stub, fn conn ->
      send(test, {:path, conn.request_path})
      Plug.Conn.send_resp(conn, 200, "x")
    end)

    {:ok, _} = S3.read("k", bucket: "restore")
    assert_receive {:path, "/restore/k"}
  end

  test "size/2 asks without reading" do
    Req.Test.stub(@stub, fn conn ->
      assert conn.method == "HEAD"
      conn |> Plug.Conn.put_resp_header("content-length", "42") |> Plug.Conn.send_resp(200, "")
    end)

    assert {:ok, 42} = S3.size("k")

    Req.Test.stub(@stub, &Plug.Conn.send_resp(&1, 404, ""))
    assert {:error, :not_found} = S3.size("k")
  end

  @tag :tmp_dir
  test "download/3 saves to a file, within the limit", %{tmp_dir: dir} do
    Req.Test.stub(@stub, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("content-length", "4")
      |> Plug.Conn.send_resp(200, if(conn.method == "HEAD", do: "", else: "data"))
    end)

    path = Path.join(dir, "out")
    assert {:error, :too_large} = S3.download("k", path, max_bytes: 3)
    refute File.exists?(path)

    assert :ok = S3.download("k", path, max_bytes: 4)
    assert File.read!(path) == "data"
    refute File.exists?(path <> ".part")
  end

  @tag :tmp_dir
  test "download/3 leaves no file when the transfer fails", %{tmp_dir: dir} do
    Req.Test.stub(@stub, fn conn ->
      if conn.method == "HEAD" do
        conn |> Plug.Conn.put_resp_header("content-length", "4") |> Plug.Conn.send_resp(200, "")
      else
        Plug.Conn.send_resp(conn, 500, "oops")
      end
    end)

    assert {:error, {:http_status, 500}} = S3.download("k", Path.join(dir, "out"))
    assert File.ls!(dir) == []
  end

  test "config: the S3 adapter needs a bucket and keys" do
    assert_raise ArgumentError, ~r/:storage\[:s3\] needs :bucket, :access_key_id/, fn ->
      put_config([])
      drop_s3_keys([:bucket, :access_key_id])
    end
  end

  # `put_config/1` merges, so a key is removed by loading the config again.
  defp drop_s3_keys(keys) do
    config = Dwarpal.Config.get()
    Dwarpal.Config.load!(update_in(config, [:storage, :s3], &Keyword.drop(&1, keys)))
  end
end
