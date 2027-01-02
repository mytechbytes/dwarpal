defmodule Dwarpal.Settings do
  @moduledoc """
  The runtime settings store (v2).

  Config files hold the **defaults**; a row in `dwarpal_settings` **overrides**
  one at runtime, so a feature can be switched on or off, or a tunable changed,
  without a deploy. A key with no row reads exactly as config says today.

  Every feature in Dwarpal follows one switching pattern:

    1. **Secrets and setup config live in config** — credentials, encryption
       keys and anything that needs a migration, read from `config/runtime.exs`,
       never stored here.
    2. **On/off lives in the database** — the enable/disable flag is a setting
       in this store, flippable at runtime, default off.
    3. **Missing config disables the feature** — `enabled?/1` is true only when
       the flag is on *and* the feature's required config is present. With the
       config absent the feature is off whatever the flag says.

  Only the keys in the registry (`keys/0`) can be overridden; everything else
  stays config-only. No secret is ever stored here, so the store needs no
  encryption.

  ## Your app's own settings

      config :dwarpal,
        settings: [
          "billing.contact": [type: :string],
          "billing.note": [type: :string, max: 280],
          "help.url": [type: :url, default: "https://example.com/help"]
        ]

  They are read and written like Dwarpal's own, with the key as a string. A
  `:url` is `http` or `https`. Store no secrets here.

  ## Reading

      Dwarpal.Settings.get("audit.store_ip")        # override or config default
      Dwarpal.Settings.enabled?("sign_in.google")   # flag AND required config

  ## Writing

      Dwarpal.Settings.put("audit.store_ip", false)
      Dwarpal.Settings.delete("audit.store_ip")     # back to the config default

  A write is validated against the key's declared type, saved, and (with
  `pubsub` configured) broadcast so every node drops its cached copy and the
  change takes effect at once. Reads are served from an ETS cache, so they cost
  no query on the hot path.

  ## Per-workspace overrides (CF-10)

  A key marked `workspace?: true` in the registry can also be overridden for a
  single workspace, which an admin with `settings:edit` changes from the
  workspace's own settings screen. The read then resolves

      workspace override → global override → config default

  so a workspace keeps the global value until it sets its own, and reverts to it
  when the override is cleared. These rows live in a separate, RLS-protected
  `dwarpal_workspace_settings` table and never exist in an identity-only
  (`:none`) app, which has no workspaces.

      Dwarpal.Settings.get("invitations.max_bulk_rows", scope)  # workspace-aware
      Dwarpal.Settings.put(scope, "invitations.max_bulk_rows", 500)
      Dwarpal.Settings.delete(scope, "invitations.max_bulk_rows")  # back to global
  """

  import Ecto.Query, warn: false

  alias Dwarpal.{Members, Query, Scope, Tenant}
  alias Dwarpal.Settings.{Setting, WorkspaceSetting}
  alias Dwarpal.Workspaces.Workspace

  @table __MODULE__
  @loaded :__loaded__
  @topic "dwarpal:settings"

  # The overridable keys. Each names its config default (`config`) and, for a
  # feature flag, the config paths that must be present for it to run
  # (`requires`). A key not listed here cannot be overridden.
  @registry %{
    "audit.enabled" => %{type: :boolean, config: [:audit, :enabled]},
    "audit.store_ip" => %{type: :boolean, config: [:audit, :store_ip]},
    "lockout.max_attempts" => %{type: :pos_integer, config: [:lockout, :max_attempts]},
    "lockout.duration_minutes" => %{type: :pos_integer, config: [:lockout, :duration_minutes]},
    "email.security_notices.new_device" => %{
      type: :boolean,
      config: [:email, :security_notices, :new_device],
      requires: [[:mailer]]
    },
    "email.security_notices.password_change" => %{
      type: :boolean,
      config: [:email, :security_notices, :password_change],
      requires: [[:mailer]]
    },
    "two_factor.enabled" => %{
      type: :boolean,
      config: [:two_factor, :enabled],
      requires: [[:encryption_key]]
    },
    "passkeys.enabled" => %{
      type: :boolean,
      config: [:passkeys, :enabled],
      requires: [[:passkeys, :rp_id], [:passkeys, :origin]]
    },
    "sso.enabled" => %{
      type: :boolean,
      config: [:sso, :enabled],
      requires: [[:encryption_key]]
    },
    "api_tokens.enabled" => %{
      type: :boolean,
      config: [:api_tokens, :enabled],
      requires: [[:token_signing_secret]]
    },
    "api_tokens.refresh_ttl_days" => %{
      type: :pos_integer,
      config: [:tokens, :refresh_ttl_days]
    },
    "service_tokens.enabled" => %{
      type: :boolean,
      config: [:service_tokens, :enabled],
      requires: [[:token_signing_secret]]
    },
    "invitations.max_bulk_rows" => %{
      type: :pos_integer,
      config: [:invitations, :max_bulk_rows],
      workspace?: true
    },
    "workspace.deleted_retention_days" => %{
      type: :pos_integer,
      config: [:workspace, :deleted_retention_days]
    },
    "site.name" => %{type: :string, max: 80, config: [:site, :name]},
    "site.support_email" => %{type: :string, max: 160, config: [:site, :support_email]},
    "site.terms_url" => %{type: :url, max: 500, config: [:site, :terms_url]},
    "site.privacy_url" => %{type: :url, max: 500, config: [:site, :privacy_url]},
    "social.x" => %{type: :url, max: 500, config: [:social, :x], workspace?: true},
    "social.linkedin" => %{type: :url, max: 500, config: [:social, :linkedin], workspace?: true},
    "social.facebook" => %{type: :url, max: 500, config: [:social, :facebook], workspace?: true},
    "social.instagram" => %{type: :url, max: 500, config: [:social, :instagram], workspace?: true},
    "social.youtube" => %{type: :url, max: 500, config: [:social, :youtube], workspace?: true},
    "social.github" => %{type: :url, max: 500, config: [:social, :github], workspace?: true},
    "custom_roles.enabled" => %{type: :boolean, config: [:custom_roles, :enabled]},
    "domains.enabled" => %{type: :boolean, config: [:domains, :enabled]},
    "custom_domains.enabled" => %{type: :boolean, config: [:custom_domains, :enabled]},
    "impersonation.enabled" => %{type: :boolean, config: [:impersonation, :enabled]},
    "account.export_enabled" => %{type: :boolean, config: [:account, :export, :enabled]},
    "workspace.export_enabled" => %{type: :boolean, config: [:workspace, :export_enabled]},
    "account.deletion_enabled" => %{type: :boolean, config: [:account, :deletion, :enabled]},
    "account.deletion_grace_days" => %{
      type: :pos_integer,
      config: [:account, :deletion, :grace_days]
    },
    "sign_in.google" => %{
      type: :boolean,
      config: [:sign_in, :google, :enabled],
      requires: [[:google, :client_id], [:google, :client_secret]]
    },
    "sign_in.microsoft" => %{
      type: :boolean,
      config: [:sign_in, :microsoft, :enabled],
      requires: [[:microsoft, :client_id], [:microsoft, :client_secret]]
    }
  }

  @doc "The pub/sub topic a settings change is announced on."
  @spec topic() :: String.t()
  def topic, do: @topic

  @doc "The overridable keys, sorted."
  @spec keys() :: [String.t()]
  def keys, do: registry() |> Map.keys() |> Enum.sort()

  # Dwarpal's keys and the app's. A key of ours cannot be redefined.
  defp registry do
    case Dwarpal.Config.get(:settings) do
      [] ->
        @registry

      own ->
        own
        |> Map.new(fn {key, opts} ->
          {Atom.to_string(key), %{type: opts[:type], default: opts[:default], max: opts[:max]}}
        end)
        |> Map.merge(@registry)
    end
  end

  defp default(%{config: path}), do: Dwarpal.Config.get(path)
  defp default(%{default: value}), do: value

  @doc "Whether `key` can be overridden."
  @spec known?(String.t()) :: boolean()
  def known?(key) when is_binary(key), do: Map.has_key?(registry(), key)

  @doc "The declared type of `key` (`:boolean`, `:pos_integer`, `:string` or `:url`), or `nil`."
  @spec type(String.t()) :: atom() | nil
  def type(key) when is_binary(key) do
    case Map.fetch(registry(), key) do
      {:ok, entry} -> entry.type
      :error -> nil
    end
  end

  @doc "The keys a workspace may override (`workspace?: true`), sorted."
  @spec workspace_keys() :: [String.t()]
  def workspace_keys do
    registry()
    |> Enum.filter(fn {_key, entry} -> entry[:workspace?] end)
    |> Enum.map(&elem(&1, 0))
    |> Enum.sort()
  end

  @doc "Whether `key` may be overridden per workspace."
  @spec workspace_overridable?(String.t()) :: boolean()
  def workspace_overridable?(key) when is_binary(key),
    do: match?(%{workspace?: true}, Map.get(registry(), key, %{}))

  @doc """
  The effective value of `key`: the database override if one is set, otherwise
  the config default. Raises for an unknown key.
  """
  @spec get(String.t()) :: term()
  def get(key) when is_binary(key) do
    entry = fetch_entry!(key)

    case fetch_override(key) do
      {:ok, value} -> value
      :error -> default(entry)
    end
  end

  @doc """
  Like `get/1`, but a value `scope`'s workspace has overridden wins over the
  global value. Only a workspace-overridable key can differ per workspace; any
  other key, and a scope with no workspace, reads exactly as `get/1`.
  """
  @spec get(String.t(), Scope.t() | Workspace.t() | nil) :: term()
  def get(key, %Scope{workspace: workspace}), do: get(key, workspace)
  def get(key, nil) when is_binary(key), do: get(key)

  def get(key, %Workspace{id: workspace_id}) when is_binary(key) do
    _entry = fetch_entry!(key)

    if workspace_overridable?(key) do
      case fetch_workspace_override(workspace_id, key) do
        {:ok, value} -> value
        :error -> get(key)
      end
    else
      get(key)
    end
  end

  @doc """
  Whether a feature is live: its flag is on **and** every config path it
  requires is present. A feature with no `requires` is just its flag.
  """
  @spec enabled?(String.t()) :: boolean()
  def enabled?(key) when is_binary(key) do
    entry = fetch_entry!(key)
    get(key) == true and requires_present?(entry)
  end

  @doc "The effective value of every overridable key, as a map. For `config.check` and the admin UI."
  @spec all() :: %{String.t() => term()}
  def all, do: Map.new(keys(), fn key -> {key, get(key)} end)

  @doc """
  Describes every overridable key: its effective `value`, the config `default`,
  and whether a runtime override is set. For `mix dwarpal.config.check` and the
  admin UI.
  """
  @spec describe() :: [%{key: String.t(), value: term(), default: term(), overridden?: boolean()}]
  def describe do
    Enum.map(keys(), fn key ->
      default = default(registry()[key])

      case fetch_override(key) do
        {:ok, value} -> %{key: key, value: value, default: default, overridden?: true}
        :error -> %{key: key, value: default, default: default, overridden?: false}
      end
    end)
  end

  @doc """
  Sets a runtime override. Validates `value` against the key's type, saves it,
  and announces the change. Returns `{:ok, value}` or `{:error, reason}`.
  """
  @spec put(String.t(), term()) :: {:ok, term()} | {:error, term()}
  def put(key, value) when is_binary(key) do
    with {:ok, _entry} <- validate(key, value) do
      write(key, value)
      {:ok, value}
    end
  end

  @doc """
  Removes a runtime override, so `key` falls back to its config default.
  Returns `{:ok, default}`. Raises for an unknown key.
  """
  @spec delete(String.t()) :: {:ok, term()}
  def delete(key) when is_binary(key) do
    entry = fetch_entry!(key)
    remove(key)
    {:ok, default(entry)}
  end

  @doc "Reloads the cache from the database. Called when another node announces a change."
  @spec reload() :: :ok
  def reload do
    if cache_available?() do
      :ets.delete(@table, @loaded)
      load()
    end

    :ok
  end

  @doc "Empties the cache. For tests, whose database rows are rolled back."
  @spec reset() :: :ok
  def reset do
    if cache_available?(), do: :ets.delete_all_objects(@table)
    :ok
  end

  # --- rows Dwarpal keeps for itself, outside the registry ---

  @doc false
  def internal_get(key) do
    case fetch_override(key) do
      {:ok, value} -> value
      :error -> nil
    end
  end

  @doc false
  def internal_put(key, value) do
    write(key, value)
    :ok
  end

  @doc false
  def internal_delete(key) do
    remove(key)
    :ok
  end

  @doc false
  def internal_list(prefix) do
    like = prefix <> "%"

    Tenant.system(fn -> repo().all(from s in Setting, where: like(s.key, ^like)) end)
    |> Enum.map(fn %Setting{key: key, value: %{"v" => value}} -> {key, value} end)
  end

  defp write(key, value) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    row = %Setting{key: key, value: %{"v" => value}, inserted_at: now, updated_at: now}

    Tenant.system(fn ->
      repo().insert!(row, on_conflict: {:replace, [:value, :updated_at]}, conflict_target: :key)
    end)

    cache_put(key, value)
    broadcast()
  end

  defp remove(key) do
    Tenant.system(fn -> repo().delete_all(from s in Setting, where: s.key == ^key) end)
    cache_delete(key)
    broadcast()
  end

  # --- per-workspace overrides (CF-10) ---

  @doc """
  Overrides a workspace-overridable `key` for `scope`'s workspace. Needs
  `settings:edit`. Validates the value against the key's type. Returns
  `{:ok, value}` or `{:error, reason}` — `:forbidden`, `{:unknown_key, key}`,
  `:not_overridable` or `{:invalid_value, key, value}`.
  """
  @spec put(Scope.t(), String.t(), term()) :: {:ok, term()} | {:error, term()}
  def put(%Scope{} = scope, key, value) when is_binary(key) do
    with :ok <- Members.check_permission(scope, "settings:edit"),
         :ok <- ensure_overridable(key),
         {:ok, _entry} <- validate(key, value) do
      workspace_id = Query.workspace_id!(scope)
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      Tenant.system(fn ->
        repo().insert!(
          %WorkspaceSetting{
            workspace_id: workspace_id,
            key: key,
            value: %{"v" => value},
            inserted_at: now,
            updated_at: now
          },
          on_conflict: {:replace, [:value, :updated_at]},
          conflict_target: [:workspace_id, :key]
        )
      end)

      {:ok, value}
    end
  end

  @doc """
  Clears a workspace's override for `key`, so it falls back to the global value.
  Needs `settings:edit`. Returns `{:ok, global_value}`.
  """
  @spec delete(Scope.t(), String.t()) :: {:ok, term()} | {:error, term()}
  def delete(%Scope{} = scope, key) when is_binary(key) do
    with :ok <- Members.check_permission(scope, "settings:edit"),
         :ok <- ensure_overridable(key) do
      workspace_id = Query.workspace_id!(scope)

      Tenant.system(fn ->
        repo().delete_all(
          from s in WorkspaceSetting, where: s.workspace_id == ^workspace_id and s.key == ^key
        )
      end)

      {:ok, get(key)}
    end
  end

  @doc """
  Describes every workspace-overridable key for `scope`'s workspace: its
  effective `value`, the inherited global `default`, and whether this workspace
  has set its own override. For the workspace settings screen.
  """
  @spec describe(Scope.t()) :: [
          %{key: String.t(), value: term(), default: term(), overridden?: boolean()}
        ]
  def describe(%Scope{workspace: workspace}) do
    Enum.map(workspace_keys(), fn key ->
      global = get(key)

      case workspace && fetch_workspace_override(workspace.id, key) do
        {:ok, value} -> %{key: key, value: value, default: global, overridden?: true}
        _ -> %{key: key, value: global, default: global, overridden?: false}
      end
    end)
  end

  defp ensure_overridable(key) do
    cond do
      not known?(key) -> {:error, {:unknown_key, key}}
      not workspace_overridable?(key) -> {:error, :not_overridable}
      true -> :ok
    end
  end

  # Read in the system context, filtered by workspace_id — the table is RLS
  # (system-bypass), and the read happens off the hot path (infrequent writes).
  defp fetch_workspace_override(workspace_id, key) do
    case Tenant.system(fn ->
           repo().get_by(WorkspaceSetting, workspace_id: workspace_id, key: key)
         end) do
      %WorkspaceSetting{value: %{"v" => value}} -> {:ok, value}
      nil -> :error
    end
  end

  # The overrides a workspace has set among `keys`, in one query.
  @doc false
  def workspace_overrides(workspace_id, keys) do
    Tenant.system(fn ->
      repo().all(
        from s in WorkspaceSetting,
          where: s.workspace_id == ^workspace_id and s.key in ^keys
      )
    end)
    |> Map.new(fn %WorkspaceSetting{key: key, value: %{"v" => value}} -> {key, value} end)
  end

  # --- validation ---

  defp validate(key, value) do
    case Map.fetch(registry(), key) do
      :error ->
        {:error, {:unknown_key, key}}

      {:ok, entry} ->
        if valid_type?(entry, value),
          do: {:ok, entry},
          else: {:error, {:invalid_value, key, value}}
    end
  end

  defp valid_type?(%{type: :boolean}, value), do: is_boolean(value)
  defp valid_type?(%{type: :pos_integer}, value), do: is_integer(value) and value > 0

  defp valid_type?(%{type: :string, max: max}, value),
    do: is_binary(value) and String.valid?(value) and String.length(value) <= max

  defp valid_type?(%{type: :url} = entry, value) do
    valid_type?(%{entry | type: :string}, value) and
      match?(
        {:ok, %URI{scheme: scheme, host: host}}
        when scheme in ["http", "https"] and is_binary(host) and host != "",
        URI.new(value)
      )
  end

  defp fetch_entry!(key) do
    case Map.fetch(registry(), key) do
      {:ok, entry} ->
        entry

      :error ->
        raise ArgumentError,
              "unknown Dwarpal setting #{inspect(key)}; known keys: #{inspect(keys())}"
    end
  end

  defp requires_present?(%{requires: paths}), do: Enum.all?(paths, &present?/1)
  defp requires_present?(_entry), do: true

  defp present?(path) do
    case Dwarpal.Config.get(path) do
      nil -> false
      "" -> false
      _ -> true
    end
  end

  # --- cache (ETS, owned by Dwarpal.Settings.Cache) ---

  defp fetch_override(key) do
    if cache_available?() do
      ensure_loaded()

      case :ets.lookup(@table, key) do
        [{^key, value}] -> {:ok, value}
        [] -> :error
      end
    else
      case Tenant.system(fn -> repo().get(Setting, key) end) do
        %Setting{value: %{"v" => value}} -> {:ok, value}
        nil -> :error
      end
    end
  end

  defp cache_put(key, value) do
    if cache_available?(), do: :ets.insert(@table, {key, value})
    :ok
  end

  defp cache_delete(key) do
    if cache_available?(), do: :ets.delete(@table, key)
    :ok
  end

  defp ensure_loaded do
    case :ets.lookup(@table, @loaded) do
      [{@loaded, true}] -> :ok
      _ -> load()
    end
  end

  defp load do
    rows = Tenant.system(fn -> repo().all(Setting) end)
    :ets.delete_all_objects(@table)

    Enum.each(rows, fn %Setting{key: key, value: %{"v" => value}} ->
      :ets.insert(@table, {key, value})
    end)

    :ets.insert(@table, {@loaded, true})
    :ok
  end

  defp cache_available?, do: :ets.whereis(@table) != :undefined

  defp broadcast do
    case Dwarpal.Config.get(:pubsub) do
      nil -> :ok
      server -> Phoenix.PubSub.broadcast(server, @topic, {:dwarpal, :settings_changed})
    end
  end

  defp repo, do: Dwarpal.Config.get(:repo)
end
