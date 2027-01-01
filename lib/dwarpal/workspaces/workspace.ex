defmodule Dwarpal.Workspaces.Workspace do
  @moduledoc """
  A workspace is the tenant: it owns data, members, a plan and active apps. It
  is identified in URLs by its `slug`.

  A slug is 3 to 40 characters of lowercase letters, digits and single hyphens,
  starting and ending with a letter or digit. Some words are reserved because
  they would clash with the app's own routes.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Dwarpal.Accounts.User

  @primary_key {:id, :binary_id, autogenerate: true}
  @type t :: %__MODULE__{}

  @slug_format ~r/^[a-z0-9]+(-[a-z0-9]+)*$/
  @slug_min 3
  @slug_max 40

  # Words an app is likely to route itself. The workspace path prefix, such as
  # "w", is added at run time.
  @reserved ~w(admin api app assets auth dev health login logout new platform register
               settings static support users www workspace workspaces)

  schema "dwarpal_workspaces" do
    field :name, :string
    field :slug, :string
    field :two_factor_roles, {:array, :string}, default: []
    field :two_factor_grace_days, :integer, default: 0
    field :two_factor_since, :utc_datetime
    field :logo_url, :string
    field :locale, :string
    field :time_zone, :string
    # Lifecycle (WS-10): "active" or "suspended"; `deleted_at` marks a
    # soft-delete that a purge job later removes.
    field :status, :string, default: "active"
    field :deleted_at, :utc_datetime
    # Free-form map for the host app (`Dwarpal.Metadata`). Never read by Dwarpal.
    field :metadata, :map, default: %{}
    belongs_to :personal_user, User, type: :binary_id

    has_many :memberships, Dwarpal.Workspaces.Membership

    timestamps(type: :utc_datetime)
  end

  @doc "True when the workspace is neither suspended nor soft-deleted."
  def active?(%__MODULE__{status: status, deleted_at: deleted_at}),
    do: status == "active" and is_nil(deleted_at)

  @doc "True when the workspace is suspended (and not deleted)."
  def suspended?(%__MODULE__{status: status, deleted_at: nil}), do: status == "suspended"
  def suspended?(%__MODULE__{}), do: false

  @doc "True when the workspace is soft-deleted."
  def deleted?(%__MODULE__{deleted_at: deleted_at}), do: not is_nil(deleted_at)

  @doc "Words that cannot be a slug."
  def reserved_slugs do
    prefix = Dwarpal.Config.get([:workspace, :path_prefix]) |> String.trim_leading("/")
    # A subdomain that is never a workspace cannot be a workspace's name either.
    subdomains = Dwarpal.Config.get([:workspace, :subdomain, :reserved]) || []

    Enum.uniq([prefix | @reserved] ++ subdomains)
  end

  @doc "True when `slug` has a valid shape and is not reserved."
  def valid_slug?(slug) when is_binary(slug) do
    String.length(slug) in @slug_min..@slug_max and Regex.match?(@slug_format, slug) and
      slug not in reserved_slugs()
  end

  def valid_slug?(_), do: false

  @doc """
  Changeset for creating a workspace.

  ## Options

    * `:validate_unique` - check the slug against the database. Defaults to
      `true`.
  """
  def create_changeset(workspace, attrs, opts \\ []) do
    profile = Dwarpal.Config.get(:profile)

    workspace
    |> cast(attrs, [:name, :slug, :logo_url, :locale, :time_zone])
    |> update_change(:slug, &normalize_slug/1)
    |> put_default(:locale, profile[:default_locale])
    |> put_default(:time_zone, profile[:default_time_zone])
    |> validate_fields(opts)
  end

  @doc "Changeset for the workspace settings (WS-08)."
  def settings_changeset(workspace, attrs, opts \\ []) do
    workspace
    |> cast(attrs, [:name, :slug, :logo_url, :locale, :time_zone])
    |> update_change(:slug, &normalize_slug/1)
    |> validate_fields(opts)
  end

  defp validate_fields(changeset, opts) do
    locales = Dwarpal.Config.get([:profile, :locales])

    changeset
    |> validate_required([:name, :slug, :locale, :time_zone])
    |> validate_length(:name, max: 100)
    |> validate_slug()
    |> validate_length(:logo_url, max: 2048)
    |> validate_format(:logo_url, ~r{^https?://}, message: "must be an http or https URL")
    |> validate_inclusion(:locale, locales)
    |> Dwarpal.TimeZones.validate_time_zone()
    |> maybe_validate_unique_slug(opts)
  end

  defp validate_slug(changeset) do
    validate_change(changeset, :slug, fn :slug, slug ->
      cond do
        String.length(slug) < @slug_min ->
          [slug: "must be at least #{@slug_min} characters"]

        String.length(slug) > @slug_max ->
          [slug: "must be at most #{@slug_max} characters"]

        not Regex.match?(@slug_format, slug) ->
          [slug: "can only have lowercase letters, digits and single hyphens between them"]

        slug in reserved_slugs() ->
          [slug: "is reserved"]

        true ->
          []
      end
    end)
  end

  defp maybe_validate_unique_slug(changeset, opts) do
    changeset =
      if Keyword.get(opts, :validate_unique, true),
        do: unsafe_validate_unique(changeset, :slug, Dwarpal.Config.get(:repo)),
        else: changeset

    unique_constraint(changeset, :slug)
  end

  defp normalize_slug(slug) when is_binary(slug), do: slug |> String.trim() |> String.downcase()
  defp normalize_slug(slug), do: slug

  defp put_default(changeset, field, value) do
    if get_field(changeset, field), do: changeset, else: put_change(changeset, field, value)
  end
end
