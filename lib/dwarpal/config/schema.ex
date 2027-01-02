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
      encryption_key: [
        type: {:custom, __MODULE__, :validate_encryption_key, []},
        default: nil,
        doc:
          "Base64-encoded 32 random bytes " <>
            "(`:crypto.strong_rand_bytes(32) |> Base.encode64()`) used to encrypt two-factor " <>
            "secrets at rest. Two-factor sign-in stays off until it is set. Keep it in a secret, " <>
            "not in source, and do not rotate it without re-encrypting stored secrets."
      ],
      token_signing_secret: [
        type: {:custom, __MODULE__, :validate_encryption_key, []},
        default: nil,
        doc:
          "Base64-encoded 32 random bytes " <>
            "(`:crypto.strong_rand_bytes(32) |> Base.encode64()`) used to sign API access tokens " <>
            "(AT-02). API tokens stay off until it is set. Keep it in a secret, not in source; " <>
            "rotating it invalidates every outstanding access token (refresh tokens still work)."
      ],
      tenancy: [
        type: {:in, Dwarpal.Tenancy.modes()},
        default: :workspaces,
        doc:
          "Whether the app uses workspaces: `:none` (identity only), `:personal` (one workspace " <>
            "per user) or `:workspaces` (workspaces people create and share). See `Dwarpal.Tenancy`."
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
          remember_me_cookie: [
            type: :string,
            default: "_dwarpal_remember_me",
            doc: "Name of the signed \"remember me\" cookie."
          ],
          secure_cookies: [
            type: :boolean,
            default: true,
            doc:
              "Send the remember-me cookie only over HTTPS. Turn off only for local HTTP development."
          ],
          sign_in_path: [
            type: {:custom, __MODULE__, :validate_local_path, []},
            default: "/users/log-in",
            doc: "Where signed-out visitors are sent to sign in."
          ],
          signed_in_path: [
            type: {:custom, __MODULE__, :validate_local_path, []},
            default: "/",
            doc:
              "Where users land after signing in, unless they were sent there from another page."
          ],
          signed_out_path: [
            type: {:custom, __MODULE__, :validate_local_path, []},
            default: "/",
            doc: "Where users land after signing out."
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
          resolver: [
            type: :atom,
            doc:
              "A module that finds the workspace of a request (see `Dwarpal.Workspaces.Resolver`). " <>
                "Default: the slug in the URL, or each user's own workspace with `tenancy: :personal`."
          ],
          path_prefix: [
            type: {:custom, __MODULE__, :validate_path_prefix, []},
            default: "/w"
          ],
          dashboard_path: [
            type: {:custom, __MODULE__, :validate_local_path, []},
            default: "/",
            doc:
              "The dashboard's path within a workspace. Change it when workspaces are served " <>
                "on subdomains and the app's home page is at `/`."
          ],
          subdomain: [
            type: :keyword_list,
            default: [],
            doc: "Subdomain resolution (WS-05), read by `Dwarpal.Workspaces.Resolver.Subdomain`.",
            keys: [
              base: [
                type: {:or, [:string, nil]},
                default: nil,
                doc:
                  "The base domain under which a workspace is the leftmost label, e.g. " <>
                    "\"app.com\" so \"acme.app.com\" is the \"acme\" workspace. Required by " <>
                    "the subdomain resolver."
              ],
              reserved: [
                type: {:list, :string},
                default: ["www"],
                doc: "Subdomains that are never a workspace, such as \"www\"."
              ]
            ]
          ],
          personal_workspace: [
            type: :boolean,
            default: false,
            doc: "Create a personal workspace on sign-up."
          ],
          dedicated: [
            type: {:or, [:string, nil]},
            default: nil,
            doc:
              "Dedicated-instance mode (WS-15): the slug of the one workspace this deployment " <>
                "serves. When set, every request resolves to it (see " <>
                "`Dwarpal.Workspaces.Resolver.Dedicated`) and the UI hides the workspace " <>
                "switcher and creation. `nil` (the default) is shared, many-workspace SaaS."
          ],
          deleted_retention_days: [
            type: :non_neg_integer,
            default: 30,
            doc: "Days before a deleted workspace is purged."
          ],
          export_enabled: [
            type: :boolean,
            default: false,
            doc:
              "Lets an owner download a JSON export of the workspace's data (WS-16). Off by " <>
                "default. Also a runtime setting (`Dwarpal.Settings`): `workspace.export_enabled`."
          ]
        ]
      ],
      sign_in: [
        type: :keyword_list,
        default: [],
        doc: "Sign-in methods (ID-01 to ID-04).",
        keys: [
          registration: [
            type: :keyword_list,
            default: [],
            doc: "How `Dwarpal.Accounts.sign_up/3` behaves.",
            keys: [
              quiet: [
                type: :boolean,
                default: false,
                doc:
                  "Never say whether an address already has an account: the answer is the same, " <>
                    "and an existing account gets a sign-in link by email."
              ]
            ]
          ],
          password: [
            type: :keyword_list,
            default: [],
            keys: [
              enabled: [type: :boolean, default: true],
              min_length: [
                type: {:custom, __MODULE__, :validate_min_length, []},
                default: 12,
                doc: "Never below #{@min_password_length}."
              ],
              legacy_hasher: [
                type: {:custom, __MODULE__, :validate_legacy_hasher, []},
                default: nil,
                doc:
                  "A module (see `Dwarpal.LegacyHasher`) that checks password hashes from another " <>
                    "system. Hashes it handles are replaced by Argon2 after a good sign-in."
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
            keys: [
              enabled: [type: :boolean, default: false],
              strategy: [
                type: :atom,
                default: Assent.Strategy.Google,
                doc:
                  "An `Assent` strategy module. Replace it only to plug in another implementation."
              ]
            ]
          ],
          microsoft: [
            type: :keyword_list,
            default: [],
            keys: [
              enabled: [type: :boolean, default: false],
              tenant: [
                type: :string,
                default: "common",
                doc: "`common`, `organizations`, `consumers` or a tenant id."
              ],
              strategy: [type: :atom, default: Assent.Strategy.AzureAD],
              trusted_tenants: [
                type: {:list, {:or, [:string, {:in, [:personal]}]}},
                default: [],
                doc:
                  "Microsoft tenants whose sign-in email is treated as verified: tenant ids, and " <>
                    "`:personal` for personal Microsoft accounts. Empty by default, so no Microsoft " <>
                    "email is trusted. Anyone who can set the email of an account in a trusted tenant " <>
                    "can take over the matching Dwarpal account, so list only tenants you control."
              ],
              email_claim: [
                type: {:in, ["email", "preferred_username"]},
                default: "email",
                doc:
                  "Which claim holds the address. `preferred_username` is the sign-in name (the UPN), " <>
                    "which is the account's own address for personal accounts."
              ]
            ]
          ]
        ]
      ],
      two_factor: [
        type: :keyword_list,
        default: [],
        doc:
          "Two-factor sign-in with an authenticator app (TOTP) and one-time recovery codes " <>
            "(ID-12). Needs `encryption_key`.",
        keys: [
          require_for_platform_roles: [
            type: :boolean,
            default: false,
            doc: "Require two-factor of anyone holding a platform role."
          ],
          setup_path: [
            type: :string,
            default: "/users/settings/two-factor",
            doc: "Where someone who must set two-factor up is sent."
          ],
          enabled: [
            type: :boolean,
            default: false,
            doc:
              "Offer two-factor sign-in. Stays off while `encryption_key` is unset. Also a " <>
                "runtime setting (`Dwarpal.Settings`): `two_factor.enabled`."
          ],
          issuer: [
            type: :string,
            default: "Dwarpal",
            doc: "The account name shown in the authenticator app (the otpauth issuer)."
          ],
          recovery_codes: [
            type: :pos_integer,
            default: 10,
            doc: "How many one-time recovery codes to generate when two-factor is turned on."
          ],
          remember_device_days: [
            type: :non_neg_integer,
            default: 30,
            doc:
              "How long a \"remember this device\" choice skips the code on that browser. " <>
                "`0` turns the choice off, so every sign-in asks for a code."
          ]
        ]
      ],
      reauth: [
        type: :keyword_list,
        default: [],
        doc: "Asking again before something sensitive (`Dwarpal.Reauth`).",
        keys: [
          enabled: [
            type: :boolean,
            default: false,
            doc:
              "Guard the sensitive actions on the generated screens. " <>
                "`mix dwarpal.install` turns it on for a new install."
          ],
          minutes: [type: :pos_integer, default: 15, doc: "How long a proof lasts."],
          path: [type: :string, default: "/users/confirm-identity", doc: "The confirm screen."]
        ]
      ],
      passkeys: [
        type: :keyword_list,
        default: [],
        doc:
          "Passwordless sign-in with passkeys (WebAuthn / FIDO2, ID-13). Stays off until " <>
            "`enabled`, `rp_id` and `origin` are all set, because WebAuthn is bound to an exact " <>
            "relying party and origin.",
        keys: [
          enabled: [
            type: :boolean,
            default: false,
            doc:
              "Offer passkeys. Stays off while `rp_id` or `origin` is unset. Also a runtime " <>
                "setting (`Dwarpal.Settings`): `passkeys.enabled`."
          ],
          rp_id: [
            type: {:or, [:string, nil]},
            default: nil,
            doc:
              "The WebAuthn relying-party id: your site's registrable domain, such as " <>
                "`\"example.com\"` (or `\"localhost\"` in development). No scheme or port."
          ],
          rp_name: [
            type: :string,
            default: "Dwarpal",
            doc: "The relying-party name the authenticator shows the user."
          ],
          origin: [
            type: {:or, [:string, {:list, :string}, nil]},
            default: nil,
            doc:
              "The exact page origin passkeys are used from, such as `\"https://example.com\"` " <>
                "(or `\"http://localhost:4000\"` in development). A list allows several."
          ],
          user_verification: [
            type: :string,
            default: "preferred",
            doc:
              "WebAuthn user-verification requirement: `\"preferred\"`, `\"required\"` or `\"discouraged\"`."
          ],
          timeout: [
            type: :pos_integer,
            default: 60_000,
            doc: "How long the browser waits for the authenticator, in milliseconds."
          ],
          register_verify: [
            type: {:or, [{:fun, 3}, :mfa]},
            doc:
              "Override the registration ceremony verification (the Wax call). For tests; " <>
                "defaults to `Wax.register/3`."
          ],
          authenticate_verify: [
            type: {:or, [{:fun, 6}, :mfa]},
            doc:
              "Override the authentication ceremony verification (the Wax call). For tests; " <>
                "defaults to `Wax.authenticate/6`."
          ]
        ]
      ],
      account: [
        type: :keyword_list,
        default: [],
        doc: "Letting a user export their personal data and delete their account (ID-16).",
        keys: [
          export: [
            type: :keyword_list,
            default: [],
            keys: [
              enabled: [
                type: :boolean,
                default: true,
                doc:
                  "Offer a personal-data export. Also a runtime setting (`Dwarpal.Settings`): " <>
                    "`account.export_enabled`."
              ]
            ]
          ],
          deletion: [
            type: :keyword_list,
            default: [],
            keys: [
              enabled: [
                type: :boolean,
                default: true,
                doc:
                  "Let a user schedule deleting their account. Also a runtime setting: " <>
                    "`account.deletion_enabled`."
              ],
              grace_days: [
                type: :pos_integer,
                default: 30,
                doc:
                  "Days between the request and the purge, during which the user can still " <>
                    "cancel. Also a runtime setting: `account.deletion_grace_days`."
              ]
            ]
          ]
        ]
      ],
      api_tokens: [
        type: :keyword_list,
        default: [],
        doc:
          "Bearer API access and refresh tokens, and personal access tokens " <>
            "(AT-02, TK-01). Needs `token_signing_secret`.",
        keys: [
          enabled: [
            type: :boolean,
            default: false,
            doc:
              "Offer API tokens. Stays off while `token_signing_secret` is unset. Also a " <>
                "runtime setting (`Dwarpal.Settings`): `api_tokens.enabled`."
          ],
          strict_scopes: [
            type: :boolean,
            default: true,
            doc:
              "Refuse a token limited to scopes on a route that names none " <>
                "(`Dwarpal.Auth.require_authenticated_api/2`). Applies to service tokens too."
          ]
        ]
      ],
      service_tokens: [
        type: :keyword_list,
        default: [],
        doc: "Service tokens for server-to-server calls (TK-02). Needs `token_signing_secret`.",
        keys: [
          enabled: [
            type: :boolean,
            default: false,
            doc:
              "Offer service tokens. Stays off while `token_signing_secret` is unset. Also a " <>
                "runtime setting (`Dwarpal.Settings`): `service_tokens.enabled`."
          ]
        ]
      ],
      maintenance: [
        type: :keyword_list,
        default: [],
        doc: "What `Dwarpal.Maintenance.run/0` cleans up (JB-01).",
        keys: [
          audit_retention_days: [
            type: {:or, [nil, :pos_integer]},
            default: nil,
            doc: "Delete audit events older than this. Unset keeps them all (JB-05)."
          ]
        ]
      ],
      api_keys: [
        type: :keyword_list,
        default: [],
        doc: "Workspace API keys (`Dwarpal.ApiKeys`). Off until `scopes` is set.",
        keys: [
          scopes: [
            type: {:list, :string},
            default: [],
            doc: "The permissions a key may hold, such as `\"inquiry:create\"`."
          ],
          modes: [
            type: {:list, {:in, [:bearer, :signed]}},
            default: [:bearer],
            doc: "`:bearer`, `:signed` or both. Signed keys need `encryption_key`."
          ],
          header_prefix: [type: :string, default: "x-dwarpal", doc: "Signed request headers."],
          accept_legacy_signatures: [
            type: :boolean,
            default: true,
            doc:
              "Also accept the older `sha256=` signature, which covers the timestamp and " <>
                "body only. Turn it off once every caller sends `v2=`."
          ]
        ]
      ],
      webhooks: [
        type: :keyword_list,
        default: [],
        doc: "Outgoing webhooks (`Dwarpal.Webhooks`). Off until `events` is set.",
        keys: [
          events: [
            type: {:list, :string},
            default: [],
            doc: "The events your app emits, such as `\"invoice.sent\"`."
          ],
          oban: [
            type: :any,
            default: Oban,
            doc: "The Oban instance that sends. `false` queues nothing: call `deliver/2`."
          ],
          header_prefix: [type: :string, default: "x-dwarpal", doc: "Header name prefix."],
          disable_after: [
            type: :pos_integer,
            default: 5,
            doc: "Deliveries that fail for good, in a row, before an endpoint is switched off."
          ],
          rotation_hours: [
            type: :pos_integer,
            default: 24,
            doc: "How long the old secret still works after a rotation."
          ],
          retention_days: [type: :pos_integer, default: 30, doc: "How long deliveries are kept."],
          allow_insecure: [
            type: :boolean,
            default: false,
            doc: "Allow http and private addresses. For tests only."
          ],
          req_options: [type: :keyword_list, default: [], doc: "Extra `Req` options."]
        ]
      ],
      usage: [
        type: :keyword_list,
        default: [],
        doc: "Usage counters (`Dwarpal.Usage`).",
        keys: [
          time_zone: [
            type: {:custom, __MODULE__, :validate_zone, []},
            default: "Etc/UTC",
            doc: "Where a day and a month begin, such as `\"Asia/Kolkata\"`."
          ],
          periods: [
            type: {:custom, __MODULE__, :validate_periods, []},
            default: [],
            doc: "`[documents: :month]`. A name not listed counts for good (`:lifetime`)."
          ]
        ]
      ],
      features: [
        type: :keyword_list,
        default: [],
        doc:
          "Feature flags (`Dwarpal.Features`), each `[name:, description:, default:]`. " <>
            "`default` is false unless given.",
        keys: [
          *: [
            type: :keyword_list,
            keys: [
              name: [
                type: {:or, [:string, :mfa]},
                required: true,
                doc:
                  "Shown to operators. A string, or `{Module, :function, args}` to translate " <>
                    "it when it is shown."
              ],
              description: [
                type: {:or, [:string, :mfa]},
                doc: "What the flag does. A string or an MFA, like `name`."
              ],
              default: [
                type: :boolean,
                default: false,
                doc: "On until an operator says otherwise."
              ]
            ]
          ]
        ]
      ],
      feature_workspace_permission: [
        type: :string,
        default: "platform_features:manage",
        doc:
          "The platform permission that switches a flag for one workspace. Switching it " <>
            "for everyone always needs `platform_features:manage`."
      ],
      admin: [
        type: :keyword_list,
        default: [],
        doc: "The platform admin screens.",
        keys: [
          path: [
            type: {:or, [:string, {:in, [false]}]},
            default: "/admin",
            doc:
              "Where the admin screens are mounted, or `false` to leave them out. Set it in " <>
                "`config/config.exs`: the router reads it when it is compiled."
          ],
          layout: [
            type: {:in, [:admin, :app]},
            default: :admin,
            doc: "`:app` keeps the admin screens inside the app's own frame."
          ]
        ]
      ],
      menu: [
        type: :keyword_list,
        default: [],
        doc: "The side menus of the generated screens.",
        keys: [
          admin: [type: :mfa, doc: "Entries of your own, called with the scope."],
          workspace: [type: :mfa, doc: "Entries of your own, called with the scope."],
          style: [
            type: {:in, [:grouped, :flat]},
            default: :grouped,
            doc: "`:flat` lists the pages of each group instead of folding them away."
          ]
        ]
      ],
      site: [
        type: :keyword_list,
        default: [],
        doc:
          "What the app says about itself (`Dwarpal.Site`). Each is also a runtime " <>
            "setting, `site.name` and so on.",
        keys: [
          name: [type: :string],
          support_email: [type: :string],
          terms_url: [type: :string],
          privacy_url: [type: :string]
        ]
      ],
      social: [
        type: :keyword_list,
        default: [],
        doc:
          "The site's social media links (`Dwarpal.SocialLinks`), none by default. " <>
            "Each is also a runtime setting, `social.x` and so on.",
        keys: [
          x: [type: :string],
          linkedin: [type: :string],
          facebook: [type: :string],
          instagram: [type: :string],
          youtube: [type: :string],
          github: [type: :string]
        ]
      ],
      previous_encryption_keys: [
        type: {:list, {:custom, __MODULE__, :validate_encryption_key, []}},
        default: [],
        doc:
          "Keys used before `encryption_key`, still read while secrets are moved to the " <>
            "new one with `mix dwarpal.encryption.rotate`."
      ],
      brand: [
        type: :keyword_list,
        default: [],
        doc: "The brand colours and logo (`Dwarpal.Brand`).",
        keys: [
          primary: [
            type: {:custom, __MODULE__, :validate_color, []},
            doc:
              "A hex colour, such as `\"#17634f\"`, for buttons, links, emails and error pages. " <>
                "Keep it dark enough to read as text on white."
          ],
          secondary: [
            type: {:custom, __MODULE__, :validate_color, []},
            doc: "The sidebar's background, in the light theme."
          ],
          accent: [
            type: {:custom, __MODULE__, :validate_color, []},
            doc: "Highlights, such as the line under the admin area's header."
          ],
          tertiary: [
            type: {:custom, __MODULE__, :validate_color, []},
            doc: "The panel beside the sign-in form."
          ],
          dark: [
            type: :keyword_list,
            default: [],
            doc:
              "The same four for the dark theme. Where one is not given, `primary`, " <>
                "`accent` and `tertiary` are adjusted from the light ones, and the " <>
                "sidebar keeps the theme's.",
            keys: [
              primary: [type: {:custom, __MODULE__, :validate_color, []}],
              secondary: [type: {:custom, __MODULE__, :validate_color, []}],
              accent: [type: {:custom, __MODULE__, :validate_color, []}],
              tertiary: [type: {:custom, __MODULE__, :validate_color, []}]
            ]
          ],
          logo: [
            type: :string,
            doc: "The logo in emails: a path on your site, or a full address. Use a PNG."
          ]
        ]
      ],
      departments: [
        type: :keyword_list,
        default: [],
        doc: "Departments inside a workspace (`Dwarpal.Departments`).",
        keys: [enabled: [type: :boolean, default: false]]
      ],
      web: [
        type: :keyword_list,
        default: [],
        doc: "The components Dwarpal ships (`Dwarpal.Web`).",
        keys: [
          gettext: [type: :atom, doc: "Your Gettext backend, for other languages or wording."],
          on_mount: [
            type: {:list, :any},
            doc:
              "Your own `on_mount` hooks, a module or `{module, argument}`, run on each " <>
                "of the package's LiveView screens (not on controller pages)."
          ],
          layouts: [
            type: :atom,
            doc: "Your layouts module; its `app/1` frames the package's screens."
          ]
        ]
      ],
      settings: [
        type: :keyword_list,
        default: [],
        doc:
          "Runtime settings your app adds to `Dwarpal.Settings`, such as " <>
            "`\"site.support_email\": [type: :string]`.",
        keys: [
          *: [
            type: :keyword_list,
            keys: [
              type: [type: {:in, [:boolean, :pos_integer, :string, :url]}, required: true],
              default: [type: :any, doc: "The value until one is set."],
              max: [type: :pos_integer, default: 500, doc: "Longest `:string` or `:url`."]
            ]
          ]
        ]
      ],
      notifications: [
        type: :keyword_list,
        default: [],
        doc: "In-app and email notifications (`Dwarpal.Notifications`). Off with no kinds.",
        keys: [
          kinds: [
            type: :keyword_list,
            default: [],
            doc:
              "The kinds your app sends, each `[name:, email:, required:, path:]`. " <>
                "`email: true` also emails it; `required: true` cannot be switched off by the " <>
                "person; `path: {Module, :function, args}` builds its link when it is shown " <>
                "(`Dwarpal.Notifications`)."
          ],
          retention_days: [
            type: {:or, [nil, :pos_integer]},
            default: 90,
            doc: "Maintenance deletes read notifications older than this. `nil` keeps them."
          ],
          oban: [
            type: :atom,
            default: Oban,
            doc: "The Oban instance that sends notification emails, when it is running."
          ]
        ]
      ],
      email: [
        type: :keyword_list,
        default: [],
        doc: "Messages Dwarpal builds and hands to the host mailer.",
        keys: [
          from: [
            type: {:custom, __MODULE__, :validate_from, []},
            doc: "Sender as `{name, address}`. Required when `:mailer` is set."
          ],
          templates: [
            type: :atom,
            default: Dwarpal.Email.Default,
            doc:
              "A module implementing `Dwarpal.Email.Templates`, to change the wording or add HTML. " <>
                "The default wording is in English and Hindi."
          ],
          html: [
            type: :boolean,
            default: true,
            doc:
              "Send an HTML part made from the text, with the brand colour and logo, when " <>
                "the templates give none."
          ],
          hook: [
            type: {:or, [nil, :atom]},
            default: nil,
            doc:
              "A module implementing `Dwarpal.Email.Hook`, called with every email before it is " <>
                "delivered, to add headers or wrap the body."
          ],
          async: [
            type: :boolean,
            default: false,
            doc:
              "Send the emails of `request_login_link/3`, `request_password_reset/3` and " <>
                "`sign_up/3` in the background, so the answer does not wait for the mail server. " <>
                "Each call can override it with `async: true | false`."
          ],
          security_notices: [
            type: :keyword_list,
            default: [],
            doc:
              "Opt-in security emails (SE-04). Both default off and are also runtime settings " <>
                "(`Dwarpal.Settings`): `email.security_notices.new_device` and " <>
                "`email.security_notices.password_change`.",
            keys: [
              new_device: [
                type: :boolean,
                default: false,
                doc: "Email the user when they sign in from a device not seen before."
              ],
              password_change: [
                type: :boolean,
                default: false,
                doc: "Email the user when their password is changed or reset."
              ]
            ]
          ]
        ]
      ],
      captcha: [
        type: :keyword_list,
        default: [],
        doc: "A check that a person is there (`Dwarpal.Captcha`). Off unless a module is set.",
        keys: [
          module: [
            type: {:or, [nil, :atom]},
            default: nil,
            doc: "A module implementing `Dwarpal.Captcha`."
          ],
          param: [
            type: :string,
            default: "captcha_token",
            doc:
              "The request parameter that holds the answer. Turnstile uses `cf-turnstile-response`."
          ],
          actions: [
            type: {:list, {:in, [:sign_in, :registration, :login_link, :password_reset]}},
            default: [:sign_in, :registration, :login_link, :password_reset],
            doc: "The actions to check."
          ]
        ]
      ],
      profile: [
        type: :keyword_list,
        default: [],
        doc: "User profile defaults (ID-15).",
        keys: [
          locales: [
            type: {:list, :string},
            default: ["en-IN", "hi-IN"],
            doc: "Locales a user can choose."
          ],
          default_locale: [type: :string, default: "en-IN"],
          default_time_zone: [type: :string, default: "Etc/UTC"]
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
      tokens: [
        type: :keyword_list,
        default: [],
        doc:
          "Lifetimes of emailed links and sign-in tokens. The magic link lifetime is `sign_in.magic_link.ttl_minutes`.",
        keys: [
          passkey_login_ttl_seconds: [
            type: :pos_integer,
            default: 60,
            doc:
              "How long the token handed from the passkey check to the sign-in request is " <>
                "valid. It works once."
          ],
          two_factor_ttl_seconds: [
            type: :pos_integer,
            default: 600,
            doc: "How long a person has to enter their two-factor code after their password."
          ],
          confirm_ttl_days: [
            type: :pos_integer,
            default: 7,
            doc: "Email verification link (ID-06)."
          ],
          reset_password_ttl_hours: [
            type: :pos_integer,
            default: 24,
            doc: "Password reset link (ID-07)."
          ],
          change_email_ttl_days: [
            type: :pos_integer,
            default: 7,
            doc: "Change-email confirmation link (ID-08)."
          ],
          access_ttl_minutes: [
            type: :pos_integer,
            default: 15,
            doc: "How long a signed API access token is valid (AT-02)."
          ],
          refresh_ttl_days: [
            type: :pos_integer,
            default: 30,
            doc:
              "How long an API refresh token is valid (AT-02). Also a runtime setting " <>
                "(`Dwarpal.Settings`): `api_tokens.refresh_ttl_days`."
          ],
          access_format: [
            type: {:in, [:internal, :jwt]},
            default: :internal,
            doc:
              "The format of API access tokens (TK-03). `:internal` (default) is Dwarpal's own " <>
                "signed token, verifiable only here. `:jwt` issues standard RS256 JWTs that any " <>
                "client or gateway can verify against the JWKS endpoint with the public key. " <>
                "Chosen in config, not at runtime, because the signing keys live in config; " <>
                "`:jwt` requires `tokens.jwt.signing_key`. Verification accepts both formats, so " <>
                "switching never rejects a token issued in the last few minutes."
          ],
          jwt: [
            type: :keyword_list,
            default: [],
            doc: "RS256 JWT access-token settings, used when `access_format` is `:jwt` (TK-03).",
            keys: [
              issuer: [
                type: :string,
                default: "dwarpal",
                doc: "The `iss` claim, and what the JWKS is published under."
              ],
              audience: [
                type: :string,
                default: "dwarpal",
                doc: "The `aud` claim; verification requires it to match."
              ],
              signing_key: [
                type: :string,
                doc:
                  "The RSA private key (PEM) that signs access tokens. Keep it in a secret, not " <>
                    "in source. Its public half is published in the JWKS; its RFC-7638 thumbprint " <>
                    "is the `kid`. Required when `access_format` is `:jwt`."
              ],
              extra_public_keys: [
                type: {:list, :string},
                default: [],
                doc:
                  "Public-key PEMs of recently rotated-out signing keys. Still accepted on " <>
                    "verification and published in the JWKS, so tokens stay valid across a key " <>
                    "rotation's overlap."
              ]
            ]
          ]
        ]
      ],
      invitations: [
        type: :keyword_list,
        default: [],
        keys: [
          ttl_days: [type: :pos_integer, default: 7],
          max_bulk_rows: [
            type: :pos_integer,
            default: 100,
            doc:
              "Most rows a single bulk CSV invite may carry (IN-03). Also a runtime setting " <>
                "(`Dwarpal.Settings`): `invitations.max_bulk_rows`."
          ]
        ]
      ],
      domains: [
        type: :keyword_list,
        default: [],
        doc:
          "Join a workspace by verified email domain (IN-04). Off until `domains.enabled` is " <>
            "set. A claimed domain must pass a DNS TXT check before it admits anyone.",
        keys: [
          enabled: [
            type: :boolean,
            default: false,
            doc: "Turns the feature on. Also a runtime setting: `domains.enabled`."
          ],
          blocklist: [
            type: {:list, :string},
            default:
              ~w(gmail.com googlemail.com outlook.com hotmail.com live.com msn.com yahoo.com
                 ymail.com icloud.com me.com mac.com aol.com proton.me protonmail.com gmx.com
                 zoho.com),
            doc: "Public email providers that may never be claimed as a workspace domain."
          ],
          dns: [
            type: {:or, [{:fun, 1}, :mfa]},
            doc:
              "How to read a domain's TXT records: a 1-arity function (or MFA) taking the " <>
                "domain and returning a list of TXT strings. Defaults to a live DNS lookup; " <>
                "override it in tests."
          ]
        ]
      ],
      custom_domains: [
        type: :keyword_list,
        default: [],
        doc:
          "Custom routing domains per workspace (WS-06). A workspace claims a hostname, proves " <>
            "control with a DNS TXT record, and requests on that host resolve to it. Off until " <>
            "`custom_domains.enabled`. Only meaningful with workspaces.",
        keys: [
          enabled: [
            type: :boolean,
            default: false,
            doc: "Turns the feature on. Also a runtime setting: `custom_domains.enabled`."
          ],
          dns: [
            type: {:or, [{:fun, 1}, :mfa]},
            doc:
              "How to read a host's TXT records: a 1-arity function (or MFA) taking the host " <>
                "and returning a list of TXT strings. Defaults to a live DNS lookup; override " <>
                "it in tests."
          ]
        ]
      ],
      plans: [
        type: :keyword_list,
        default: [],
        doc:
          "Defaults for a workspace that has no plan row (AP-03). Billing writes real " <>
            "limits with `Dwarpal.Plans.put/2`; these apply until it does.",
        keys: [
          enabled: [
            type: :boolean,
            default: true,
            doc:
              "`false` turns trials and expiry off: no banner, no operator controls, nothing " <>
                "read-only. Limits written with `Dwarpal.Plans.put/2` still apply."
          ],
          max_extension_days: [
            type: :pos_integer,
            default: 3650,
            doc: "Most days an operator may add to a trial at once."
          ],
          default_name: [
            type: :string,
            default: "free",
            doc: "The plan name reported for a workspace with no plan row."
          ],
          default_seats: [
            type: :pos_integer,
            doc:
              "Seat limit (members plus open invitations) for a workspace with no plan row. " <>
                "Unlimited when unset."
          ],
          default_apps: [
            type: {:list, :string},
            doc:
              "App ids that may be switched on in a workspace with no plan row. All when unset."
          ],
          trial: [
            type: {:custom, __MODULE__, :validate_trial, []},
            doc:
              "`{3, :month}` or `{14, :day}`: a new workspace starts on a trial this long " <>
                "(AP-05). No trial when unset."
          ],
          on_expiry: [
            type: {:in, [:read_only, :default_plan]},
            default: :read_only,
            doc:
              "What an ended trial or paid period does: `:read_only` blocks writes, " <>
                "`:default_plan` falls back to the default limits (AP-06)."
          ],
          notice_days: [
            type: {:list, :non_neg_integer},
            default: [14, 3, 0],
            doc: "Owners are told this many days before the end. `[]` tells nobody."
          ]
        ]
      ],
      roles: [
        type: :keyword_list,
        default: [
          owner: :all,
          admin: [
            "members:manage",
            "apps:manage",
            "settings:edit",
            "roles:manage",
            "webhooks:manage",
            "api_keys:manage",
            "members:export",
            "members:import",
            "invitations:export",
            "invitations:import",
            "departments:export",
            "departments:import",
            "department_members:export",
            "department_members:import",
            "roles:export",
            "roles:import",
            "domains:export",
            "custom_domains:export",
            "apps:export",
            "api_keys:export",
            "webhooks:export",
            "audit:export"
          ],
          manager: [],
          member: [],
          viewer: []
        ],
        doc:
          "Role name to `:all` or a list of permission strings such as `\"invoice:create\"` (CF-06). " <>
            "A role named `:owner` is required.",
        keys: [*: [type: {:custom, __MODULE__, :validate_role_permissions, []}]]
      ],
      role_switching: [
        type: :boolean,
        default: false,
        doc:
          "A member with several roles acts in one at a time, chosen from the top bar. " <>
            "Off, the permissions of all their roles apply at once."
      ],
      custom_roles: [
        type: :keyword_list,
        default: [],
        doc:
          "Per-workspace custom roles (RP-08): roles a workspace defines for itself in the " <>
            "database, on top of the config `:roles`. Off until enabled; only meaningful with " <>
            "workspaces.",
        keys: [
          enabled: [
            type: :boolean,
            default: false,
            doc:
              "Turns custom roles on. When on, a member with `roles:manage` can create roles " <>
                "granting any permission they themselves hold (never `:all`)."
          ]
        ]
      ],
      platform_roles: [
        type: :keyword_list,
        default: [
          platform_admin: :all,
          support: [
            "platform_workspaces:read",
            "platform_users:read",
            "platform_users:impersonate"
          ]
        ],
        doc:
          "Roles for the people who run the platform, kept apart from workspace roles (RP-06). " <>
            "Holding one gives no access to any workspace's data. Grant them with `Dwarpal.Platform`.",
        keys: [*: [type: {:custom, __MODULE__, :validate_role_permissions, []}]]
      ],
      impersonation: [
        type: :keyword_list,
        default: [],
        doc:
          "Viewing the app as another user for support (AD-03). Off until the `impersonation.enabled` " <>
            "setting turns it on; starting one needs the platform permission `platform_users:impersonate`.",
        keys: [
          enabled: [
            type: :boolean,
            default: false,
            doc: "The default for the `impersonation.enabled` runtime setting."
          ],
          ttl_seconds: [
            type: :pos_integer,
            default: 1800,
            doc: "How long an impersonation lasts before it lapses. Default 30 minutes."
          ]
        ]
      ],
      apps: [
        type: :keyword_list,
        default: [],
        doc:
          "The apps that run on the platform (AP-01), as `app_id: [name: \"GST\", permissions: [...], default: true]`. " <>
            "`permissions` are the ones the app owns: they only count in a workspace where the app is on. " <>
            "`default` says whether new workspaces have it on. Give the permissions to roles under `:roles`.",
        keys: [
          *: [
            type: :keyword_list,
            keys: [
              name: [type: :string, required: true, doc: "Shown to people."],
              permissions: [
                type: {:custom, __MODULE__, :validate_app_permissions, []},
                default: []
              ],
              default: [type: :boolean, default: true]
            ]
          ]
        ]
      ],
      pubsub: [
        type: :atom,
        doc:
          "The host's `Phoenix.PubSub` name. When set, open LiveViews pick up role changes and removals right away."
      ],
      rate_limits: [
        type: :keyword_list,
        default: [],
        doc:
          "Action name to `{count, unit}` (SE-01). Applied per IP address and per email (or user). " <>
            "Actions left out use the defaults: `sign_in: {5, :minute}`, `magic_link: {3, :minute}`, " <>
            "`reset_password: {3, :minute}`, `invite: {20, :hour}`, `bulk_invite: {200, :hour}`, `test_email: {5, :hour}`. Add your own and check them with `Dwarpal.RateLimit.check/2`.",
        keys: [*: [type: {:custom, __MODULE__, :validate_rate_limit, []}]]
      ],
      rate_limit_store: [
        type: :atom,
        default: Dwarpal.RateLimit.ETS,
        doc:
          "Where the counters are kept: a module implementing `Dwarpal.RateLimit.Store`. " <>
            "The default is in memory on one node; give a shared store when you run several nodes."
      ],
      lockout: [
        type: :keyword_list,
        default: [],
        doc:
          "Temporary lock of password sign-in after repeated failures (SE-02). Magic link and social sign-in " <>
            "keep working, and a password reset clears the lock. The user is emailed when it happens.",
        keys: [
          max_attempts: [
            type: :pos_integer,
            default: 5,
            doc: "Failed password attempts before the lock."
          ],
          duration_minutes: [type: :pos_integer, default: 15]
        ]
      ],
      audit: [
        type: :keyword_list,
        default: [],
        doc: "The audit log of security events (AU-01). See `Dwarpal.Audit`.",
        keys: [
          enabled: [type: :boolean, default: true],
          store_ip: [
            type: :boolean,
            default: true,
            doc: "Record the IP address of sign-in events."
          ]
        ]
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
      storage: [
        type: :keyword_list,
        default: [],
        doc: "Where workspace files are kept (see `Dwarpal.Files`).",
        keys: [
          adapter: [
            type: :atom,
            default: Dwarpal.Storage.Local,
            doc: "`Dwarpal.Storage.Local`, `Dwarpal.Storage.S3`, or your own `Dwarpal.Storage`."
          ],
          max_size_bytes: [
            type: :pos_integer,
            default: 10_000_000,
            doc: "Largest single file. Files are read into memory, so keep this modest."
          ],
          quota_bytes: [
            type: {:or, [:pos_integer, {:in, [:infinity]}]},
            default: 1_073_741_824,
            doc: "Total size of one workspace's files."
          ],
          allowed_types: [
            type: {:list, :string},
            default: [
              "image/png",
              "image/jpeg",
              "image/gif",
              "image/webp",
              "application/pdf"
            ],
            doc: "Content types that may be uploaded. Checked against the file's bytes too."
          ],
          local: [
            type: :keyword_list,
            default: [],
            keys: [
              root: [
                type: :string,
                default: "priv/dwarpal_storage",
                doc: "Folder for `Dwarpal.Storage.Local`. Keep it out of any public folder."
              ]
            ]
          ],
          s3: [
            type: :keyword_list,
            default: [],
            doc:
              "For `Dwarpal.Storage.S3`: AWS S3, OCI Object Storage (S3 compatibility API), MinIO, R2. Set the keys in `config/runtime.exs`.",
            keys: [
              bucket: [type: :string],
              region: [type: :string, default: "us-east-1"],
              endpoint: [
                type: :string,
                doc: "Base URL. Defaults to AWS: `https://s3.<region>.amazonaws.com`."
              ],
              access_key_id: [type: :string],
              secret_access_key: [type: :string],
              path_style: [
                type: :boolean,
                default: true,
                doc: "`endpoint/bucket/key` when true, `bucket.endpoint/key` when false."
              ],
              url_expires_in: [
                type: :pos_integer,
                default: 300,
                doc: "Seconds a signed download link works."
              ],
              req_options: [
                type: :keyword_list,
                default: [],
                doc: "Extra options for `Req`, such as `plug:` in tests."
              ]
            ]
          ]
        ]
      ],
      callbacks: [
        type: :atom,
        doc: "A module with optional callbacks for app events (HI-04). See `Dwarpal.Callbacks`."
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
      ],
      sso: [
        type: :keyword_list,
        default: [],
        doc:
          "Enterprise SSO per workspace (ID-14). Each workspace's provider is configured in the " <>
            "database (`Dwarpal.Sso`); these keys are the global switch and test seams.",
        keys: [
          enabled: [
            type: :boolean,
            default: false,
            doc:
              "Master switch for workspace SSO. Also a runtime setting (`sso.enabled`), which " <>
                "needs `encryption_key` set to store provider secrets."
          ],
          allow_private_addresses: [
            type: :boolean,
            default: false,
            doc:
              "Allows a provider on a private network, or over plain http. A workspace " <>
                "admin types the address, so leave it off unless you trust every one of them."
          ],
          authorize_fun: [type: {:or, [{:fun, 1}, :mfa]}],
          callback_fun: [type: {:or, [{:fun, 2}, :mfa]}]
        ]
      ]
    ]
  end

  @doc "Checks that span several keys."
  def cross_validate(config, raw \\ []) do
    with :ok <- check_tenancy(config, raw),
         :ok <- check_shared_host(config),
         :ok <- check_owner_role(config),
         :ok <- check_email_from(config),
         :ok <- check_notification_kinds(config),
         :ok <- check_webhooks(config),
         :ok <- check_api_keys(config),
         :ok <- check_profile(config),
         :ok <- check_provider_credentials(config, :google),
         :ok <- check_provider_credentials(config, :microsoft),
         :ok <- check_storage(config),
         :ok <- check_jwt(config),
         :ok <- check_apps(config) do
      :ok
    end
  end

  # JWT access tokens (TK-03) need a signing key to sign with.
  defp check_jwt(config) do
    tokens = Keyword.get(config, :tokens, [])

    if tokens[:access_format] == :jwt and is_nil(get_in(tokens, [:jwt, :signing_key])) do
      error(
        "tokens.access_format is :jwt but tokens.jwt.signing_key is not set; " <>
          "add the RSA private key PEM, or use access_format: :internal",
        [:tokens, :jwt, :signing_key]
      )
    else
      :ok
    end
  end

  # Settings that need workspaces, in an app set up without them. Only what the
  # app set itself is checked in `raw`: a default is not a conflict.
  defp check_tenancy(config, raw) do
    tenancy = Keyword.fetch!(config, :tenancy)
    workspace = Keyword.fetch!(config, :workspace)
    explicit_personal = get_in(raw, [:workspace, :personal_workspace])

    cond do
      tenancy == :none and workspace[:personal_workspace] ->
        error(
          "workspace.personal_workspace is on but tenancy is :none, so there are no workspaces; " <>
            "turn it off or set tenancy: :personal",
          [:workspace, :personal_workspace]
        )

      tenancy == :none and Keyword.fetch!(config, :apps) != [] ->
        error(
          "apps are switched on per workspace, but tenancy is :none; " <>
            "remove :apps or set tenancy: :workspaces",
          [:apps]
        )

      tenancy == :none and get_in(raw, [:rls, :enabled]) == true ->
        error(
          "rls.enabled is on but tenancy is :none, so there are no tenant tables to protect; " <>
            "remove it (row-level security is off without workspaces) or set tenancy: :workspaces",
          [:rls, :enabled]
        )

      tenancy == :personal and explicit_personal == false ->
        error(
          "workspace.personal_workspace is off but tenancy is :personal, which gives every user " <>
            "a personal workspace; remove it or set tenancy: :workspaces",
          [:workspace, :personal_workspace]
        )

      true ->
        :ok
    end
  end

  # Permissions Dwarpal itself checks. An app may not own them: switching the
  # app off would then lock people out of switching it back on.
  @core_permissions ["members:manage", "apps:manage", "roles:manage"] ++
                      Dwarpal.DataTransfer.permissions()

  defp check_apps(config) do
    apps = Keyword.fetch!(config, :apps)

    with :ok <- check_app_ids(apps) do
      owned = Enum.flat_map(apps, fn {id, opts} -> Enum.map(opts[:permissions], &{&1, id}) end)

      case Enum.find(owned, fn {permission, _id} -> permission in @core_permissions end) do
        {permission, id} ->
          error("app #{inspect(id)} cannot own #{inspect(permission)}; Dwarpal uses it", [:apps])

        nil ->
          check_unique_owners(owned)
      end
    end
  end

  defp check_app_ids(apps) do
    case Enum.find(apps, fn {id, _} ->
           not Regex.match?(~r/^[a-z][a-z0-9_]*$/, Atom.to_string(id))
         end) do
      nil ->
        :ok

      {id, _} ->
        error("app id #{inspect(id)} must be lowercase letters, digits and underscores", [:apps])
    end
  end

  defp check_unique_owners(owned) do
    owned
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.find(fn {_permission, ids} -> length(ids) > 1 end)
    |> case do
      nil ->
        :ok

      {permission, ids} ->
        error("permission #{inspect(permission)} is claimed by several apps: #{inspect(ids)}", [
          :apps
        ])
    end
  end

  defp check_webhooks(config) do
    events = get_in(config, [:webhooks, :events])
    oban = get_in(config, [:webhooks, :oban])

    cond do
      events == [] ->
        :ok

      is_nil(config[:encryption_key]) ->
        error("webhooks need encryption_key, to store their secrets", [:webhooks])

      oban != false and not Code.ensure_loaded?(Oban) ->
        error("webhooks need the :oban dependency (or webhooks: [oban: false])", [:webhooks])

      true ->
        :ok
    end
  end

  # A key acts with no user, so it may not hold Dwarpal's own management.
  @not_for_keys ~w(api_keys:manage members:manage apps:manage roles:manage settings:edit webhooks:manage)

  defp check_api_keys(config) do
    scopes = get_in(config, [:api_keys, :scopes]) || []
    modes = get_in(config, [:api_keys, :modes]) || []

    cond do
      scopes == [] ->
        :ok

      reserved = Enum.find(scopes, &(&1 in @not_for_keys)) ->
        error("an API key cannot hold #{inspect(reserved)}", [:api_keys, :scopes])

      modes == [] ->
        error("name at least one of :bearer and :signed", [:api_keys, :modes])

      :signed in modes and is_nil(config[:encryption_key]) ->
        error("signed API keys need encryption_key", [:api_keys, :modes])

      true ->
        :ok
    end
  end

  @kind_keys [:name, :email, :required, :path]

  defp check_notification_kinds(config) do
    kinds = get_in(config, [:notifications, :kinds])

    case Enum.find(kinds, fn {_kind, opts} ->
           not (Keyword.keyword?(opts) and opts -- Keyword.take(opts, @kind_keys) == [] and
                  is_binary(opts[:name]) and
                  match?(
                    {m, f, a} when is_atom(m) and is_atom(f) and is_list(a),
                    opts[:path] || {M, :f, []}
                  ))
         end) do
      nil ->
        :ok

      {kind, _} ->
        error(
          ":notifications[:kinds][#{inspect(kind)}] takes name: (required), email:, required: " <>
            "and path: {Module, :function, args}",
          [:notifications]
        )
    end
  end

  defp check_storage(config) do
    storage = Keyword.fetch!(config, :storage)

    if storage[:adapter] == Dwarpal.Storage.S3 do
      missing = Enum.reject([:bucket, :access_key_id, :secret_access_key], &storage[:s3][&1])

      case missing do
        [] ->
          :ok

        keys ->
          error(":storage[:s3] needs #{Enum.map_join(keys, ", ", &inspect/1)}", [:storage, :s3])
      end
    else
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

  defp check_email_from(config) do
    if Keyword.get(config, :mailer) && is_nil(get_in(config, [:email, :from])) do
      error(":email[:from] is required when :mailer is set", [:email])
    else
      :ok
    end
  end

  defp check_profile(config) do
    profile = Keyword.fetch!(config, :profile)

    cond do
      profile[:default_locale] not in profile[:locales] ->
        error(":profile[:default_locale] must be one of :profile[:locales]", [:profile])

      not valid_time_zone?(profile[:default_time_zone]) ->
        error(":profile[:default_time_zone] must look like \"Area/City\"", [:profile])

      true ->
        :ok
    end
  end

  @doc false
  # No time zone database is bundled, so only the shape is checked.
  def valid_time_zone?(zone) when is_binary(zone),
    do: Regex.match?(~r/^[A-Za-z_]+(\/[A-Za-z0-9_+\-]+)+$/, zone)

  def valid_time_zone?(_), do: false

  @doc false
  def validate_zone(zone) do
    if valid_time_zone?(zone),
      do: {:ok, zone},
      else: {:error, "must look like \"Area/City\", got: #{inspect(zone)}"}
  end

  def validate_periods(periods) do
    if Keyword.keyword?(periods) and
         Enum.all?(periods, fn {_, p} -> p in [:day, :month, :lifetime] end),
       do: {:ok, periods},
       else: {:error, "takes name: :day | :month | :lifetime, got: #{inspect(periods)}"}
  end

  def validate_trial(nil), do: {:ok, nil}

  def validate_trial({count, unit})
      when is_integer(count) and count > 0 and unit in [:day, :month],
      do: {:ok, {count, unit}}

  def validate_trial(other),
    do: {:error, "expected {count, :day} or {count, :month}, got: #{inspect(other)}"}

  def validate_from({name, address} = value) when is_binary(name) and is_binary(address) do
    if String.contains?(address, "@"),
      do: {:ok, value},
      else: {:error, "expected {name, address} with an email address, got: #{inspect(value)}"}
  end

  def validate_from(other),
    do: {:error, "expected {name, address}, got: #{inspect(other)}"}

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
  def validate_legacy_hasher(nil), do: {:ok, nil}

  def validate_legacy_hasher(module) when is_atom(module) do
    if Code.ensure_loaded?(module) and function_exported?(module, :handles?, 1) and
         function_exported?(module, :verify, 2) do
      {:ok, module}
    else
      {:error,
       "expected a module with handles?/1 and verify/2 (Dwarpal.LegacyHasher), got: #{inspect(module)}. " <>
         "For bcrypt, add {:bcrypt_elixir, \"~> 3.0\"} to your dependencies and use Dwarpal.LegacyHasher.Bcrypt."}
    end
  end

  def validate_legacy_hasher(other),
    do: {:error, "expected a module or nil, got: #{inspect(other)}"}

  @doc false
  def validate_min_length(value) when is_integer(value) and value >= @min_password_length,
    do: {:ok, value}

  def validate_min_length(value),
    do:
      {:error, "expected an integer of at least #{@min_password_length}, got: #{inspect(value)}"}

  @doc false
  def validate_color(value) when is_binary(value) do
    if value =~ ~r/\A#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6})\z/,
      do: {:ok, value},
      else: {:error, "expected a hex colour such as \"#17634f\", got: #{inspect(value)}"}
  end

  def validate_color(value), do: {:error, "expected a hex colour, got: #{inspect(value)}"}

  def validate_encryption_key(nil), do: {:ok, nil}

  def validate_encryption_key(value) when is_binary(value) do
    case Base.decode64(value) do
      {:ok, <<_::binary-size(32)>>} ->
        {:ok, value}

      _ ->
        {:error,
         "expected base64 of exactly 32 bytes (`:crypto.strong_rand_bytes(32) " <>
           "|> Base.encode64()`), got: #{inspect(value)}"}
    end
  end

  def validate_encryption_key(value),
    do: {:error, "expected a base64 string or nil, got: #{inspect(value)}"}

  @doc false
  def validate_local_path(value) when is_binary(value) do
    if local_path?(value),
      do: {:ok, value},
      else: {:error, "expected a local path such as \"/users/log-in\", got: #{inspect(value)}"}
  end

  def validate_local_path(value),
    do: {:error, "expected a local path such as \"/users/log-in\", got: #{inspect(value)}"}

  @doc """
  True for a path on this site: starts with a single `/`, so it cannot point
  to another host (`//evil.example`, `/\\evil.example`).
  """
  def local_path?("/" <> rest), do: not String.starts_with?(rest, ["/", "\\"])
  def local_path?(_), do: false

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
  def validate_app_permissions(list) when is_list(list) do
    case validate_role_permissions(list) do
      {:ok, list} -> {:ok, list}
      {:error, message} -> {:error, message}
    end
  end

  def validate_app_permissions(other),
    do: {:error, "expected a list of permission strings, got: #{inspect(other)}"}

  @doc false
  def validate_rate_limit({count, unit} = value)
      when is_integer(count) and count > 0 and unit in @rate_units,
      do: {:ok, value}

  def validate_rate_limit(other),
    do:
      {:error,
       "expected {count, unit} with count > 0 and unit one of #{inspect(@rate_units)}, got: #{inspect(other)}"}
end
