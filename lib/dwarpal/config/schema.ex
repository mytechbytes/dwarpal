defmodule Dwarpal.Config.Schema do
  @moduledoc false

  @permission_format ~r/^[a-z][a-z0-9_]*:[a-z][a-z0-9_]*$/
  @rate_units [:second, :minute, :hour, :day]

  # Security minimum: shorter passwords are never accepted (CF-01).
  @min_password_length 8

  def definition do
    [
      repo: [
        type: :atom,
        required: true,
        doc: "The host app's `Ecto.Repo`."
      ],
      endpoint: [
        type: :atom,
        doc: "The host app's Phoenix endpoint, used to build links in emails."
      ],
      mailer: [
        type: :atom,
        doc: "The host app's Swoosh mailer. Dwarpal builds messages and hands them to it."
      ],
      identity: [
        type: :keyword_list,
        default: [],
        doc: "Where accounts live (CF-09).",
        keys: [
          mode: [
            type: {:in, [:per_product, :shared]},
            default: :per_product,
            doc: "`:per_product` keeps its own accounts; `:shared` uses a shared sign-in host."
          ],
          shared_host: [
            type: :string,
            doc: "Host of the shared sign-in. Required when `mode` is `:shared`."
          ]
        ]
      ],
      auth: [
        type: :keyword_list,
        default: [],
        doc: "How a signed-in user is recognised.",
        keys: [
          transports: [
            type: {:list, {:in, [:cookie, :bearer]}},
            default: [:cookie],
            doc: "`[:cookie]`, `[:bearer]` or both."
          ],
          access_token_minutes: [type: :pos_integer, default: 15],
          refresh_token_days: [type: :pos_integer, default: 30]
        ]
      ],
      workspace: [
        type: :keyword_list,
        default: [],
        doc: "Workspace (tenant) behaviour.",
        keys: [
          label: [
            type: :string,
            default: "Workspace",
            doc: "The UI term for a tenant (CF-05)."
          ],
          resolve_by: [
            type: {:list, {:in, [:slug, :subdomain, :custom_domain]}},
            default: [:slug]
          ],
          path_prefix: [
            type: {:custom, __MODULE__, :validate_path_prefix, []},
            default: "/w"
          ],
          personal_workspace: [
            type: :boolean,
            default: false,
            doc: "Create a personal workspace on sign-up."
          ],
          deleted_retention_days: [
            type: :non_neg_integer,
            default: 30,
            doc: "Days before a deleted workspace is purged."
          ]
        ]
      ],
      sign_in: [
        type: :keyword_list,
        default: [],
        doc: "Sign-in methods (ID-01 to ID-04).",
        keys: [
          password: [
            type: :keyword_list,
            default: [],
            keys: [
              enabled: [type: :boolean, default: true],
              min_length: [
                type: {:custom, __MODULE__, :validate_min_length, []},
                default: 12,
                doc: "Never below #{@min_password_length}."
              ]
            ]
          ],
          magic_link: [
            type: :keyword_list,
            default: [],
            keys: [
              enabled: [type: :boolean, default: true],
              ttl_minutes: [type: :pos_integer, default: 15]
            ]
          ],
          google: [
            type: :keyword_list,
            default: [],
            keys: [enabled: [type: :boolean, default: false]]
          ],
          microsoft: [
            type: :keyword_list,
            default: [],
            keys: [
              enabled: [type: :boolean, default: false],
              tenant: [type: :string, default: "common"]
            ]
          ]
        ]
      ],
      session: [
        type: :keyword_list,
        default: [],
        doc: "Session lifetime (CF-07).",
        keys: [
          ttl_days: [type: :pos_integer, default: 14],
          remember_me_days: [type: :pos_integer, default: 60]
        ]
      ],
      invitations: [
        type: :keyword_list,
        default: [],
        keys: [ttl_days: [type: :pos_integer, default: 7]]
      ],
      roles: [
        type: :keyword_list,
        default: [
          owner: :all,
          admin: ["members:manage", "apps:manage", "settings:edit"],
          manager: [],
          member: [],
          viewer: []
        ],
        doc:
          "Role name to `:all` or a list of permission strings such as `\"invoice:create\"` (CF-06). " <>
            "A role named `:owner` is required.",
        keys: [*: [type: {:custom, __MODULE__, :validate_role_permissions, []}]]
      ],
      rate_limits: [
        type: :keyword_list,
        default: [sign_in: {5, :minute}, magic_link: {3, :minute}],
        doc: "Endpoint name to `{count, unit}`.",
        keys: [*: [type: {:custom, __MODULE__, :validate_rate_limit, []}]]
      ],
      rls: [
        type: :keyword_list,
        default: [],
        doc: "Postgres row-level security.",
        keys: [
          enabled: [type: :boolean, default: true],
          db_role: [type: :string, default: "app_user"]
        ]
      ],
      apps: [
        type: {:list, :atom},
        default: [],
        doc: "App modules registered with Dwarpal."
      ],
      google: [
        type: :keyword_list,
        doc: "Google OAuth credentials. Set in `config/runtime.exs`, never compiled in.",
        keys: [client_id: [type: :string], client_secret: [type: :string]]
      ],
      microsoft: [
        type: :keyword_list,
        doc: "Microsoft OAuth credentials. Set in `config/runtime.exs`, never compiled in.",
        keys: [client_id: [type: :string], client_secret: [type: :string]]
      ]
    ]
  end

  @doc "Checks that span several keys."
  def cross_validate(config) do
    with :ok <- check_shared_host(config),
         :ok <- check_owner_role(config),
         :ok <- check_provider_credentials(config, :google),
         :ok <- check_provider_credentials(config, :microsoft) do
      :ok
    end
  end

  defp check_shared_host(config) do
    identity = Keyword.fetch!(config, :identity)

    if identity[:mode] == :shared and is_nil(identity[:shared_host]) do
      error(":identity[:shared_host] is required when :identity[:mode] is :shared", [:identity])
    else
      :ok
    end
  end

  defp check_owner_role(config) do
    if Keyword.has_key?(Keyword.fetch!(config, :roles), :owner) do
      :ok
    else
      error("the :roles option must define an :owner role", [:roles])
    end
  end

  defp check_provider_credentials(config, provider) do
    enabled? = get_in(config, [:sign_in, provider, :enabled])
    credentials = Keyword.get(config, provider, [])

    cond do
      not enabled? ->
        :ok

      is_binary(credentials[:client_id]) and is_binary(credentials[:client_secret]) ->
        :ok

      true ->
        error(
          "sign_in #{provider} is enabled, so config :dwarpal, :#{provider} needs " <>
            ":client_id and :client_secret (set them in config/runtime.exs)",
          [provider]
        )
    end
  end

  defp error(message, key_path) do
    {:error,
     %NimbleOptions.ValidationError{
       message: message,
       key: List.first(key_path),
       keys_path: key_path
     }}
  end

  @doc false
  def validate_min_length(value) when is_integer(value) and value >= @min_password_length,
    do: {:ok, value}

  def validate_min_length(value),
    do:
      {:error, "expected an integer of at least #{@min_password_length}, got: #{inspect(value)}"}

  @doc false
  def validate_path_prefix("/" <> rest = value) when rest != "" do
    if String.ends_with?(value, "/"),
      do: {:error, "must not end with \"/\", got: #{inspect(value)}"},
      else: {:ok, value}
  end

  def validate_path_prefix(value),
    do: {:error, "expected a path starting with \"/\", such as \"/w\", got: #{inspect(value)}"}

  @doc false
  def validate_role_permissions(:all), do: {:ok, :all}

  def validate_role_permissions(list) when is_list(list) do
    case Enum.reject(list, &valid_permission?/1) do
      [] ->
        {:ok, list}

      invalid ->
        {:error, "permissions must look like \"resource:action\", invalid: #{inspect(invalid)}"}
    end
  end

  def validate_role_permissions(other),
    do: {:error, "expected :all or a list of permission strings, got: #{inspect(other)}"}

  defp valid_permission?(permission) when is_binary(permission),
    do: Regex.match?(@permission_format, permission)

  defp valid_permission?(_), do: false

  @doc false
  def validate_rate_limit({count, unit} = value)
      when is_integer(count) and count > 0 and unit in @rate_units,
      do: {:ok, value}

  def validate_rate_limit(other),
    do:
      {:error,
       "expected {count, unit} with count > 0 and unit one of #{inspect(@rate_units)}, got: #{inspect(other)}"}
end
