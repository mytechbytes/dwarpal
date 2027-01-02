defmodule Dwarpal.DataTransfer do
  @moduledoc """
  Who may export or import each list of the screens.

  Every list has a permission of its own, such as `members:export` and
  `members:import`. A workspace's are held by `owner` and `admin` in the default
  roles, and the platform's (`platform_users:export` and the like) by
  `platform_admin`. An app with its own `roles` or `platform_roles` adds them
  where it wants them.

  A permission here never shows more than the screen does: exporting or
  importing also needs whatever the screen itself needs, such as `audit:read`
  for the audit log.

  Each export and import is audited, as `data.exported` and `data.imported`.
  """

  alias Dwarpal.{Audit, Scope, Tabular}

  # `view` is what the screen needs, `manage` what adding rows needs.
  @datasets %{
    "members" => %{export: "members:export", import: "members:import", manage: "members:manage"},
    "invitations" => %{
      export: "invitations:export",
      import: "invitations:import",
      view: "members:manage",
      manage: "members:manage"
    },
    "departments" => %{
      export: "departments:export",
      import: "departments:import",
      manage: "departments:manage"
    },
    "department_members" => %{
      export: "department_members:export",
      import: "department_members:import",
      manage: "departments:manage"
    },
    "roles" => %{export: "roles:export", import: "roles:import", manage: "roles:manage"},
    "domains" => %{export: "domains:export", view: "members:manage"},
    "custom_domains" => %{export: "custom_domains:export", view: "members:manage"},
    "apps" => %{export: "apps:export", view: "apps:manage"},
    "api_keys" => %{export: "api_keys:export", view: "api_keys:manage"},
    "webhooks" => %{export: "webhooks:export", view: "webhooks:manage"},
    "audit" => %{export: "audit:export", view: "audit:read"},
    "platform_users" => %{
      export: "platform_users:export",
      view: "platform_users:read",
      platform: true
    },
    "platform_workspaces" => %{
      export: "platform_workspaces:export",
      view: "platform_workspaces:read",
      platform: true
    },
    "platform_roles" => %{
      export: "platform_roles:export",
      view: "platform_roles:manage",
      platform: true
    },
    "platform_audit" => %{
      export: "platform_audit:export",
      view: "platform_audit:read",
      platform: true
    }
  }

  @doc "Every export and import permission of the workspace screens."
  @spec permissions() :: [String.t()]
  def permissions do
    for({_name, rules} <- @datasets, !rules[:platform], key <- [:export, :import], rules[key]) do
      rules[key]
    end
    |> Enum.sort()
  end

  @doc "True when the scope may download the list."
  @spec can_export?(Scope.t() | nil, String.t()) :: boolean()
  def can_export?(scope, dataset) do
    case Map.fetch(@datasets, dataset) do
      {:ok, rules} -> holds?(scope, rules, [rules[:export], rules[:view]])
      :error -> false
    end
  end

  @doc "True when the scope may add rows to the list from a file."
  @spec can_import?(Scope.t() | nil, String.t()) :: boolean()
  def can_import?(scope, dataset) do
    case Map.fetch(@datasets, dataset) do
      {:ok, %{import: permission} = rules} ->
        holds?(scope, rules, [permission, rules[:view], rules[:manage]])

      _ ->
        false
    end
  end

  defp holds?(scope, rules, permissions) do
    can? = if rules[:platform], do: &Dwarpal.platform_can?/2, else: &Dwarpal.can?/2
    Enum.all?(permissions, &(is_nil(&1) or can?.(scope, &1)))
  end

  @doc "Raises `Dwarpal.ForbiddenError` unless `can_export?/2`."
  @spec authorize_export!(Scope.t(), String.t()) :: :ok
  def authorize_export!(scope, dataset) do
    rules = Map.fetch!(@datasets, dataset)
    authorize!(scope, rules, [rules[:view], rules[:export]])
  end

  @doc "Raises `Dwarpal.ForbiddenError` unless `can_import?/2`."
  @spec authorize_import!(Scope.t(), String.t()) :: :ok
  def authorize_import!(scope, dataset) do
    rules = Map.fetch!(@datasets, dataset)
    permission = Map.fetch!(rules, :import)
    authorize!(scope, rules, [rules[:view], rules[:manage], permission])
  end

  defp authorize!(scope, rules, permissions) do
    authorize =
      if rules[:platform], do: &Dwarpal.platform_authorize!/2, else: &Dwarpal.authorize!/2

    for permission <- permissions, permission, do: authorize.(scope, permission)
    :ok
  end

  @doc "The file formats the list can be downloaded in."
  @spec formats(String.t()) :: [Tabular.format()]
  def formats(dataset) do
    text = if dataset in ["audit", "platform_audit"], do: [:txt], else: []
    pdf = if Tabular.pdf?(), do: [:pdf], else: []
    [:xlsx, :csv] ++ pdf ++ text
  end

  @doc false
  # An export or import in the audit log, in the workspace or on the platform.
  def audit(%Scope{} = scope, action, dataset, metadata) do
    workspace = if Map.fetch!(@datasets, dataset)[:platform], do: nil, else: scope.workspace

    Audit.log(action,
      workspace: workspace,
      actor: scope.user,
      metadata: Map.put(metadata, :list, dataset)
    )
  end
end
