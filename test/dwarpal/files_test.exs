defmodule Dwarpal.FilesTest do
  # Changes the global config and the shared in-memory storage.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers
  import ExUnit.CaptureLog

  alias Dwarpal.Files
  alias Dwarpal.Files.Cleanup
  alias Dwarpal.Files.File, as: StoredFile
  alias Dwarpal.{MissingScopeError, Scope, Tenant, TestStorage}

  @png <<0x89, "PNG\r\n", 0x1A, "\n", 0, 0, 0, 13, "IHDR">>

  setup do
    TestStorage.reset()
    on_exit(&TestStorage.reset/0)

    owner = confirmed_user_fixture()
    workspace = workspace_fixture(owner, %{slug: "files-a"})
    other_owner = confirmed_user_fixture()
    other = workspace_fixture(other_owner, %{slug: "files-b"})

    %{
      owner: owner,
      workspace: workspace,
      scope: workspace_scope(owner, workspace),
      other_scope: workspace_scope(other_owner, other)
    }
  end

  defp upload(scope, data \\ @png, name \\ "logo.png", type \\ "image/png") do
    Files.put_binary(scope, data, filename: name, content_type: type)
  end

  describe "put_binary/3" do
    test "stores the bytes and records the file", %{
      scope: scope,
      owner: owner,
      workspace: workspace
    } do
      assert {:ok, file} = upload(scope)

      assert file.workspace_id == workspace.id
      assert file.uploaded_by_id == owner.id
      assert file.name == "logo.png"
      assert file.content_type == "image/png"
      assert file.size == byte_size(@png)
      assert file.checksum == :crypto.hash(:sha256, @png) |> Base.encode16(case: :lower)
      assert TestStorage.stored?(file.storage_key)
    end

    test "keys start with the workspace and never contain the file name", %{
      scope: scope,
      workspace: workspace
    } do
      {:ok, file} = upload(scope, @png, "../../etc/passwd.png")

      assert String.starts_with?(file.storage_key, "workspaces/#{workspace.id}/")
      refute file.storage_key =~ "passwd"
      refute file.storage_key =~ ".."
      assert file.name == "passwd.png"
    end

    test "a job-style scope with no user stores the file with no uploader", %{
      workspace: workspace
    } do
      {:ok, file} = upload(Scope.new(workspace: workspace))
      assert is_nil(file.uploaded_by_id)
    end

    test "cleans odd file names", %{scope: scope} do
      for {given, expected} <- [
            {"C:\\Users\\me\\photo.png", "photo.png"},
            {"a/b/c.png", "c.png"},
            {"bad\x00name\x1F.png", "badname.png"},
            {"  spaced.png  ", "spaced.png"},
            {"", "file"},
            {"..", "file"},
            {String.duplicate("x", 300), String.duplicate("x", 255)}
          ] do
        {:ok, file} = upload(scope, @png, given)
        assert file.name == expected, inspect(given)
      end
    end

    test "treats the claimed type as a plain type", %{scope: scope} do
      assert {:ok, %{content_type: "image/png"}} = upload(scope, @png, "a.png", "Image/PNG; x=y")

      assert {:ok, %{content_type: "image/jpeg"}} =
               upload(scope, <<0xFF, 0xD8, 0xFF, 1>>, "a.jpg", "image/jpg")
    end

    test "refuses an empty file", %{scope: scope} do
      assert {:error, :empty} = upload(scope, "")
    end

    test "refuses a file over the size limit and stores nothing", %{scope: scope} do
      put_config(storage: [max_size_bytes: 10])

      assert {:error, :too_large} = upload(scope, @png)
      assert TestStorage.keys() == []
      assert Files.list(scope) == []
    end

    test "refuses a type that is not allowed", %{scope: scope} do
      assert {:error, :type_not_allowed} = upload(scope, "x", "run.sh", "application/x-sh")
      assert {:error, :type_not_allowed} = upload(scope, @png, "a.png", nil)
      assert {:error, :type_not_allowed} = upload(scope, @png, "a.png", "")
      assert TestStorage.keys() == []
    end

    test "refuses bytes that do not match the claimed type", %{scope: scope} do
      assert {:error, :type_mismatch} =
               upload(scope, "<script>alert(1)</script>", "x.png", "image/png")

      assert {:error, :type_mismatch} = upload(scope, @png, "x.pdf", "application/pdf")
      assert TestStorage.keys() == []
    end

    test "accepts a type with no signature when the config allows it", %{scope: scope} do
      put_config(storage: [allowed_types: ["text/plain", "image/png"]])
      assert {:ok, %{content_type: "text/plain"}} = upload(scope, "hello", "a.txt", "text/plain")
      assert {:error, :type_mismatch} = upload(scope, @png, "a.txt", "text/plain")
    end

    test "enforces the workspace quota", %{scope: scope, other_scope: other_scope} do
      size = byte_size(@png)
      put_config(storage: [quota_bytes: size * 2])

      assert {:ok, _} = upload(scope)
      assert {:ok, _} = upload(scope)
      assert {:error, :quota_exceeded} = upload(scope)
      assert Files.usage(scope) == size * 2
      assert length(TestStorage.keys()) == 2

      # The quota is per workspace.
      assert {:ok, _} = upload(other_scope)
    end

    test "a file freed by a delete counts again", %{scope: scope} do
      put_config(storage: [quota_bytes: byte_size(@png)])

      {:ok, file} = upload(scope)
      assert {:error, :quota_exceeded} = upload(scope)
      {:ok, _} = Files.delete(scope, file.id)
      assert {:ok, _} = upload(scope)
    end

    test "has no quota when set to :infinity", %{scope: scope} do
      put_config(storage: [quota_bytes: :infinity])
      assert {:ok, _} = upload(scope)
    end

    test "returns the storage error and records nothing", %{scope: scope} do
      TestStorage.fail(:put, :disk_full)

      assert {:error, {:storage, :disk_full}} = upload(scope)
      assert Files.list(scope) == []
    end
  end

  describe "put/3" do
    @describetag :tmp_dir

    test "stores an upload from disk", %{scope: scope, tmp_dir: dir} do
      path = Path.join(dir, "upload-123")
      File.write!(path, @png)

      upload = %{path: path, filename: "from-form.png", content_type: "image/png"}
      assert {:ok, file} = Files.put(scope, upload)
      assert file.name == "from-form.png"
      assert {:ok, @png} = Files.read(scope, file.id)
    end

    test "checks the size before reading the file", %{scope: scope, tmp_dir: dir} do
      put_config(storage: [max_size_bytes: 5])
      path = Path.join(dir, "big")
      File.write!(path, @png)

      assert {:error, :too_large} =
               Files.put(scope, %{path: path, filename: "a.png", content_type: "image/png"})
    end

    test "an unreadable upload is reported", %{scope: scope, tmp_dir: dir} do
      missing = %{path: Path.join(dir, "gone"), filename: "a.png", content_type: "image/png"}
      assert {:error, :unreadable} = Files.put(scope, missing)
    end
  end

  describe "finding, reading and listing" do
    test "get/2 and read/2", %{scope: scope} do
      {:ok, file} = upload(scope)

      assert {:ok, %StoredFile{id: id}} = Files.get(scope, file.id)
      assert id == file.id
      assert {:ok, @png} = Files.read(scope, file.id)
      assert {:ok, @png} = Files.read(scope, file)
    end

    test "an id that is not a file, or not even a UUID, is not found", %{scope: scope} do
      assert {:error, :not_found} = Files.get(scope, Ecto.UUID.generate())
      assert {:error, :not_found} = Files.get(scope, "not-a-uuid")
      assert {:error, :not_found} = Files.read(scope, "not-a-uuid")
    end

    test "list/2 gives newest first and can page", %{scope: scope} do
      {:ok, first} = upload(scope, @png, "one.png")
      {:ok, second} = upload(scope, @png, "two.png")
      {:ok, third} = upload(scope, @png, "three.png")

      for {file, time} <- [
            {first, ~U[2026-01-01 00:00:00Z]},
            {second, ~U[2026-01-02 00:00:00Z]},
            {third, ~U[2026-01-03 00:00:00Z]}
          ] do
        TestRepo.update_all(from(f in StoredFile, where: f.id == ^file.id),
          set: [inserted_at: time]
        )
      end

      assert Enum.map(Files.list(scope), & &1.name) == ["three.png", "two.png", "one.png"]
      assert Enum.map(Files.list(scope, limit: 2), & &1.name) == ["three.png", "two.png"]
      assert Enum.map(Files.list(scope, limit: 2, offset: 2), & &1.name) == ["one.png"]
    end

    test "read/2 detects bytes that changed in storage", %{scope: scope} do
      {:ok, file} = upload(scope)
      TestStorage.tamper(file.storage_key, "something else")

      assert {:error, :corrupt} = Files.read(scope, file.id)
    end

    test "read/2 reports an object that is missing from storage", %{scope: scope} do
      {:ok, file} = upload(scope)
      :ok = TestStorage.delete(file.storage_key)

      assert {:error, :not_found} = Files.read(scope, file.id)
    end

    test "url/3 asks the adapter for a signed link", %{scope: scope} do
      {:ok, file} = upload(scope)
      assert {:ok, "https://files.test/" <> rest} = Files.url(scope, file.id)
      assert rest =~ file.storage_key
      assert {:error, :not_found} = Files.url(scope, Ecto.UUID.generate())
    end

    test "usage/1 is zero for a workspace with no files", %{scope: scope} do
      assert Files.usage(scope) == 0
    end
  end

  describe "deleting" do
    test "removes the record and the stored object", %{scope: scope} do
      {:ok, file} = upload(scope)

      assert {:ok, %StoredFile{}} = Files.delete(scope, file.id)
      assert {:error, :not_found} = Files.get(scope, file.id)
      refute TestStorage.stored?(file.storage_key)
      assert {:error, :not_found} = Files.delete(scope, file.id)
    end

    test "keeps the key for a retry when the object cannot be removed", %{scope: scope} do
      {:ok, file} = upload(scope)
      TestStorage.fail(:delete, :unavailable)

      log = capture_log(fn -> assert {:ok, _} = Files.delete(scope, file.id) end)
      assert log =~ "could not delete"

      assert {:error, :not_found} = Files.get(scope, file.id)

      assert [%Cleanup{storage_key: key, last_error: ":unavailable"}] =
               Tenant.system(fn -> TestRepo.all(Cleanup) end)

      assert key == file.storage_key
      assert TestStorage.stored?(file.storage_key)
    end

    test "purge_cleanups/1 removes the leftovers once storage works again", %{scope: scope} do
      {:ok, file} = upload(scope)
      TestStorage.fail(:delete, :unavailable)
      capture_log(fn -> Files.delete(scope, file.id) end)

      # Still failing: the attempt is counted and the row stays.
      assert %{deleted: 0, failed: 1} = Files.purge_cleanups()
      assert [%Cleanup{attempts: 1}] = Tenant.system(fn -> TestRepo.all(Cleanup) end)

      TestStorage.reset()
      :ok = TestStorage.put(file.storage_key, "x", "text/plain")

      assert %{deleted: 1, failed: 0} = Files.purge_cleanups()
      refute TestStorage.stored?(file.storage_key)
      assert Tenant.system(fn -> TestRepo.all(Cleanup) end) == []
      assert %{deleted: 0, failed: 0} = Files.purge_cleanups()
    end

    test "a second failed delete of the same key does not duplicate the row", %{scope: scope} do
      {:ok, file} = upload(scope)
      TestStorage.fail(:delete, :unavailable)
      capture_log(fn -> Files.delete(scope, file.id) end)

      # Saving the same key again bumps the counter instead of adding a row.
      capture_log(fn ->
        {:ok, _} = Tenant.transaction(scope, fn -> save_cleanup_again(scope, file) end)
      end)

      assert [%Cleanup{attempts: 1}] = Tenant.system(fn -> TestRepo.all(Cleanup) end)
    end

    defp save_cleanup_again(scope, file) do
      TestRepo.insert!(
        %Cleanup{
          workspace_id: scope.workspace.id,
          storage_key: file.storage_key,
          last_error: "again"
        },
        on_conflict: [set: [last_error: "again"], inc: [attempts: 1]],
        conflict_target: :storage_key
      )
    end
  end

  describe "a scope without a workspace" do
    test "raises everywhere, so a missing scope is caught early" do
      scope = Scope.for_user(confirmed_user_fixture())

      for fun <- [
            fn -> upload(scope) end,
            fn -> Files.put(scope, %{path: "x", filename: "a", content_type: "image/png"}) end,
            fn -> Files.get(scope, Ecto.UUID.generate()) end,
            fn -> Files.get(scope, "bad") end,
            fn -> Files.list(scope) end,
            fn -> Files.read(scope, Ecto.UUID.generate()) end,
            fn -> Files.delete(scope, Ecto.UUID.generate()) end,
            fn -> Files.usage(scope) end
          ] do
        assert_raise MissingScopeError, fun
      end
    end
  end

  describe "isolation between workspaces" do
    test "another workspace cannot find, read, link or delete a file by id", %{
      scope: scope,
      other_scope: other_scope
    } do
      {:ok, file} = upload(scope)

      assert {:error, :not_found} = Files.get(other_scope, file.id)
      assert {:error, :not_found} = Files.read(other_scope, file.id)
      assert {:error, :not_found} = Files.url(other_scope, file.id)
      assert {:error, :not_found} = Files.delete(other_scope, file.id)

      # Handing over the other workspace's struct changes nothing.
      assert {:error, :not_found} = Files.read(other_scope, file)
      assert {:error, :not_found} = Files.delete(other_scope, file)

      assert {:ok, @png} = Files.read(scope, file.id)
    end

    test "listing and usage cover only the workspace's own files", %{
      scope: scope,
      other_scope: other_scope
    } do
      {:ok, mine} = upload(scope, @png, "mine.png")
      {:ok, theirs} = upload(other_scope, @png, "theirs.png")

      assert [%{id: id}] = Files.list(scope)
      assert id == mine.id
      assert [%{id: other_id}] = Files.list(other_scope)
      assert other_id == theirs.id
      assert Files.usage(scope) == byte_size(@png)
    end

    test "a record whose key points into another workspace is refused", %{
      scope: scope,
      other_scope: other_scope
    } do
      {:ok, theirs} = upload(other_scope, @png, "secret.png")
      {:ok, mine} = upload(scope)

      # Simulates a bug or a tampered row: my record now points at their object
      # (their own record is gone, since two records cannot share a key).
      TestRepo.delete_all(from(f in StoredFile, where: f.id == ^theirs.id))

      TestRepo.update_all(from(f in StoredFile, where: f.id == ^mine.id),
        set: [storage_key: theirs.storage_key]
      )

      assert {:error, :not_found} = Files.read(scope, mine.id)
      assert {:error, :not_found} = Files.url(scope, mine.id)
      assert {:error, :not_found} = Files.delete(scope, mine.id)
      assert TestStorage.stored?(theirs.storage_key)
    end

    test "under row-level security, queries see only the workspace's files", %{
      scope: scope,
      other_scope: other_scope,
      workspace: workspace
    } do
      put_config(rls: [enabled: true])
      {:ok, mine} = upload(scope)
      {:ok, _theirs} = upload(other_scope)

      TestRepo.query!("SET LOCAL ROLE #{Dwarpal.Migration.app_role()}")

      # An unfiltered query still sees nothing without a workspace, and only
      # this workspace's rows with one.
      assert TestRepo.all(StoredFile) == []

      assert {:ok, [%{id: id}]} =
               Tenant.transaction(workspace.id, fn -> TestRepo.all(StoredFile) end)

      assert id == mine.id

      assert [%{id: ^id}] = Files.list(scope)
      assert {:ok, @png} = Files.read(scope, id)
      assert {:error, :not_found} = Files.get(other_scope, id)

      # Cleanup rows are hidden from workspaces: only the system context sees them.
      assert TestRepo.all(Cleanup) == []
      assert {:ok, []} = Tenant.transaction(workspace.id, fn -> TestRepo.all(Cleanup) end)
    end

    test "a file cannot be recorded for another workspace under row-level security", %{
      scope: scope,
      other_scope: other_scope
    } do
      put_config(rls: [enabled: true])
      TestRepo.query!("SET LOCAL ROLE #{Dwarpal.Migration.app_role()}")

      assert_raise Postgrex.Error, ~r/row-level security/, fn ->
        Tenant.transaction(scope, fn ->
          TestRepo.insert!(%StoredFile{
            workspace_id: other_scope.workspace.id,
            name: "x",
            content_type: "image/png",
            size: 1,
            checksum: "x",
            storage_key: "workspaces/#{other_scope.workspace.id}/forged"
          })
        end)
      end
    end
  end
end
