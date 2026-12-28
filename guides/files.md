# Files

Workspace files: store, read, list and delete. There is no browser UI; you call
it from your own upload forms.

```elixir
{:ok, file} = Dwarpal.Files.put(scope, upload)                 # a Plug.Upload
{:ok, file} = Dwarpal.Files.put_binary(scope, data, filename: "a.png", content_type: "image/png")
{:ok, data} = Dwarpal.Files.read(scope, file.id)
{:ok, url}  = Dwarpal.Files.url(scope, file.id)                # when the adapter can
{:ok, _}    = Dwarpal.Files.delete(scope, file.id)
```

## Adapters

```elixir
# Local disk (development, single node)
config :dwarpal, storage: [adapter: Dwarpal.Storage.Local, local: [root: "priv/uploads"]]

# S3 or compatible (AWS, MinIO, OCI object storage)
config :dwarpal,
  storage: [
    adapter: Dwarpal.Storage.S3,
    s3: [bucket: "my-bucket", region: "ap-south-1", endpoint: "https://...", path_style: true]
  ]
```

Put `access_key_id` and `secret_access_key` in `config/runtime.exs`. Dwarpal
signs requests itself (SigV4), so there is no AWS client dependency.

## Direct uploads and large files

`Dwarpal.Files` passes a file through your app. For big ones, use the adapter
directly:

```elixir
storage = Dwarpal.Storage.adapter()

{:ok, url} = storage.signed_upload_url(key, expires_in: 3600)  # the browser PUTs here
:ok        = storage.download(key, path, max_bytes: 25_000_000)
{:ok, url} = storage.signed_url(key, filename: "photo.jpg")
```

These calls check no scope, quota or type: build keys under the workspace
yourself, and treat what was uploaded as untrusted until you have checked it.
The bucket's CORS rules must allow `PUT` from your site. The local adapter
cannot make links.

## Isolation

- Every call needs a scope with a workspace and raises
  `Dwarpal.MissingScopeError` without one.
- File records are under row-level security and every lookup also filters by
  workspace, so a workspace cannot find another's file by id.
- Storage keys start with `workspaces/<workspace id>/` and use a random id,
  never the file name. A record whose key does not match its workspace is
  refused on read.

## Limits

`max_size_bytes`, `allowed_types` and `quota_bytes` per workspace, under
`storage:`. Types are checked against the file's bytes, not its name or the
header the browser sent. `put/3` can return `:empty`, `:too_large`,
`:type_not_allowed`, `:type_mismatch`, `:quota_exceeded`, `:unreadable` or
`{:storage, reason}`.

Deleting removes the record first. If the object cannot be deleted, it is kept
in a cleanup table; schedule `Dwarpal.Files.purge_cleanups/1` (for example with
Oban) to retry.
