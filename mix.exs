defmodule Dwarpal.MixProject do
  use Mix.Project

  @version "4.5.1"
  @source_url "https://github.com/mytechbytes/dwarpal"

  def project do
    [
      app: :dwarpal,
      version: @version,
      elixir: "~> 1.15",
      elixirc_paths: elixirc_paths(Mix.env()),
      # For the hooks written beside the components in `Dwarpal.Web`.
      compilers: [:phoenix_live_view] ++ Mix.compilers(),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases(),
      test_coverage: [tool: ExCoveralls],
      description: "Identity, workspaces (tenants), roles and data isolation for Phoenix apps.",
      package: package(),
      docs: docs(),
      source_url: @source_url
    ]
  end

  def cli do
    [
      preferred_envs: [
        precommit: :test,
        coveralls: :test,
        "coveralls.detail": :test,
        "coveralls.html": :test,
        "coveralls.json": :test
      ]
    ]
  end

  def application do
    [
      extra_applications: [:logger, :xmerl],
      mod: {Dwarpal.Application, []}
    ]
  end

  # Run `mix precommit` before committing: it runs what CI runs, so a failure is
  # found here instead of there. `mix test` alone is the quick check.
  defp aliases do
    [
      precommit: ["cmd scripts/precommit.sh"]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:ecto_sql, "~> 3.12"},
      {:postgrex, ">= 0.0.0"},
      {:nimble_options, "~> 1.1"},
      {:nimble_totp, "~> 1.0"},
      {:wax_, "~> 0.7"},
      {:argon2_elixir, "~> 4.1"},
      {:bcrypt_elixir, "~> 3.0", optional: true},
      {:swoosh, "~> 1.17"},
      {:assent, "~> 0.3"},
      {:jose, "~> 1.11"},
      {:req, "~> 0.5"},
      {:typst, "~> 0.6", optional: true},
      {:telemetry, "~> 1.0"},
      {:gettext, "~> 1.0"},
      {:oban, "~> 2.19", optional: true},
      {:igniter, "~> 0.6", optional: true},
      {:phoenix, "~> 1.8"},
      {:phoenix_live_view, "~> 1.1"},
      {:excoveralls, "~> 0.18", only: :test},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false}
    ]
  end

  defp package do
    [
      licenses: ["MIT"],
      links: %{"Website" => "https://dwarpal.mytechbytes.in", "GitHub" => @source_url},
      files: ~w(lib priv guides mix.exs README.md CHANGELOG.md LICENSE)
    ]
  end

  defp docs do
    [
      main: "getting-started",
      source_ref: "v#{@version}",
      source_url: @source_url,
      # The screens are used through `Dwarpal.Web.Router`, not called.
      filter_modules: fn module, _ -> not screen?(inspect(module)) end,
      skip_code_autolink_to: &screen?/1,
      extras: [
        "guides/getting-started.md",
        "guides/tutorial.md",
        "guides/sample-apps.md",
        "guides/tenancy.md",
        "guides/features.md",
        "guides/identity.md",
        "guides/api-access.md",
        "guides/api-keys.md",
        "guides/webhooks.md",
        "guides/workspaces.md",
        "guides/roles-and-members.md",
        "guides/departments.md",
        "guides/apps.md",
        "guides/plans.md",
        "guides/domains.md",
        "guides/files.md",
        "guides/notifications.md",
        "guides/emails.md",
        "guides/background-jobs.md",
        "guides/events.md",
        "guides/security-and-audit.md",
        "guides/import-export.md",
        "guides/settings.md",
        "guides/screens-and-translations.md",
        "guides/extending.md",
        "guides/mix-tasks.md",
        "guides/testing.md",
        "guides/upgrading.md",
        "guides/importing.md",
        "guides/database.md",
        "guides/troubleshooting.md",
        "CHANGELOG.md",
        "README.md"
      ],
      groups_for_extras: [
        "Start here": ~r{guides/(getting-started|tutorial|sample-apps)\.md},
        Guides: ~r{guides/},
        About: ["CHANGELOG.md", "README.md"]
      ],
      groups_for_modules: [
        Core: [
          Dwarpal,
          Dwarpal.Scope,
          Dwarpal.Config,
          Dwarpal.Metadata,
          Dwarpal.Tenancy,
          Dwarpal.TenancyError,
          Dwarpal.Permissions,
          Dwarpal.Callbacks,
          Dwarpal.Maintenance,
          Dwarpal.Maintenance.Worker,
          Dwarpal.Maintenance.Scheduler,
          Dwarpal.Notifications,
          Dwarpal.Notifications.Notification,
          Dwarpal.Features,
          Dwarpal.Usage,
          Dwarpal.TwoFactorPolicy,
          Dwarpal.Reauth,
          Dwarpal.Webhooks,
          Dwarpal.Webhooks.Address,
          Dwarpal.Plug.ClientIP,
          Dwarpal.ApiKeys
        ],
        Identity: [
          Dwarpal.Accounts,
          Dwarpal.Accounts.User,
          Dwarpal.ApiTokens,
          Dwarpal.Accounts.ApiToken,
          Dwarpal.ServiceTokens,
          Dwarpal.ServiceToken,
          Dwarpal.Identities,
          Dwarpal.OAuth,
          Dwarpal.Auth,
          Dwarpal.Auth.LiveHooks,
          Dwarpal.Impersonation,
          Dwarpal.Passkeys,
          Dwarpal.Accounts.Passkey,
          Dwarpal.Sso,
          Dwarpal.Workspaces.SsoConnection,
          Dwarpal.LegacyHasher,
          Dwarpal.LegacyHasher.Bcrypt,
          Dwarpal.Import,
          Dwarpal.UserAgent
        ],
        "Workspaces and isolation": [
          Dwarpal.Workspaces,
          Dwarpal.Workspaces.Plugs,
          Dwarpal.Workspaces.Resolver,
          Dwarpal.Workspaces.Resolver.Slug,
          Dwarpal.Workspaces.Resolver.Personal,
          Dwarpal.Workspaces.Resolver.CustomDomain,
          Dwarpal.Workspaces.Resolver.Subdomain,
          Dwarpal.Workspaces.Resolver.Dedicated,
          Dwarpal.Workspaces.Workspace,
          Dwarpal.Workspaces.Membership,
          Dwarpal.Tenant,
          Dwarpal.Query,
          Dwarpal.Migration,
          Dwarpal.Worker
        ],
        "Members, roles and apps": [
          Dwarpal.Members,
          Dwarpal.Roles,
          Dwarpal.Roles.WorkspaceRole,
          Dwarpal.Invitations,
          Dwarpal.Invitations.Invitation,
          Dwarpal.Workspaces.Domains,
          Dwarpal.Workspaces.Domain,
          Dwarpal.Workspaces.CustomDomains,
          Dwarpal.Workspaces.CustomDomain,
          Dwarpal.Platform,
          Dwarpal.Admin,
          Dwarpal.Apps,
          Dwarpal.Plans,
          Dwarpal.Plans.WorkspacePlan,
          Dwarpal.Components,
          Dwarpal.Departments,
          Dwarpal.Departments.Roles,
          Dwarpal.Departments.Members,
          Dwarpal.Departments.Reporting,
          Dwarpal.Departments.Profile,
          Dwarpal.Departments.Department,
          Dwarpal.Departments.Role,
          Dwarpal.Departments.Member,
          Dwarpal.Departments.Person,
          Dwarpal.Web,
          Dwarpal.Web.CoreComponents,
          Dwarpal.Web.UIComponents,
          Dwarpal.Web.Translate,
          Dwarpal.Web.Router,
          Dwarpal.Web.ErrorHTML,
          Dwarpal.Brand,
          Dwarpal.Events
        ],
        Files: [~r/^Dwarpal\.(Files|Storage|Avatars)/],
        "Security and audit": [
          Dwarpal.Audit,
          Dwarpal.Audit.Event,
          Dwarpal.DataTransfer,
          Dwarpal.DataImport,
          Dwarpal.Tabular,
          Dwarpal.TwoFactor,
          Dwarpal.Accounts.UserTotp,
          Dwarpal.Crypto,
          Dwarpal.Crypto.Rotation,
          Dwarpal.Doctor,
          Dwarpal.Captcha,
          Dwarpal.RateLimit,
          Dwarpal.RateLimit.Store,
          Dwarpal.RateLimit.ETS,
          Dwarpal.Telemetry
        ],
        Settings: [
          Dwarpal.Settings,
          Dwarpal.Settings.Setting,
          Dwarpal.Settings.WorkspaceSetting,
          Dwarpal.Settings.Cache
        ],
        "Screens and emails": [
          Dwarpal.UI,
          Dwarpal.Locale,
          Dwarpal.TimeZones,
          Dwarpal.Gettext,
          Dwarpal.Email.Templates,
          Dwarpal.Email.Hook,
          Dwarpal.Email.Default
        ],
        Testing: [Dwarpal.TestHelpers],
        Errors: [
          Dwarpal.ForbiddenError,
          Dwarpal.MissingScopeError,
          Dwarpal.Apps.NotEnabledError,
          Dwarpal.Workspaces.NotFoundError,
          Dwarpal.Workspaces.SuspendedError,
          Dwarpal.Workspaces.SsoSessionError
        ]
      ]
    ]
  end

  defp screen?(name),
    do: name =~ ~r/^Dwarpal\.Web\.(\w+Live\.|\w+(Controller|HTML)$)/
end
