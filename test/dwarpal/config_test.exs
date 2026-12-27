defmodule Dwarpal.ConfigTest do
  use ExUnit.Case, async: false

  alias Dwarpal.Config

  @minimal [repo: MyApp.Repo]

  describe "load!/1 warnings (CF-12)" do
    import ExUnit.CaptureLog

    setup do
      original = Config.get()
      on_exit(fn -> Config.load!(original) end)
      %{original: original}
    end

    test "names the options that have no effect yet", %{original: original} do
      opts =
        Keyword.merge(original,
          identity: [mode: :shared, shared_host: "id.example.com"],
          auth: [transports: [:cookie, :bearer]]
        )

      log = capture_log(fn -> Config.load!(opts) end)

      assert log =~ "identity: [mode: :shared] has no effect"
      assert log =~ "auth: [transports: ...] has no effect"
    end

    test "says nothing with the defaults", %{original: original} do
      opts = Keyword.drop(original, [:identity, :auth])

      refute capture_log(fn -> Config.load!(opts) end) =~ "has no effect"
    end
  end

  describe "validate/1 defaults" do
    test "applies documented defaults to a minimal config" do
      assert {:ok, config} = Config.validate(@minimal)

      assert config[:identity] == [mode: :per_product]
      assert config[:auth][:transports] == [:cookie]
      assert config[:workspace][:label] == "Workspace"
      assert config[:workspace][:resolve_by] == [:slug]
      assert config[:workspace][:path_prefix] == "/w"
      assert config[:workspace][:personal_workspace] == false
      assert config[:workspace][:deleted_retention_days] == 30
      assert config[:sign_in][:password][:enabled] == true
      assert config[:sign_in][:password][:min_length] == 12
      assert config[:sign_in][:magic_link][:ttl_minutes] == 15
      assert config[:sign_in][:google][:enabled] == false
      assert config[:sign_in][:microsoft][:tenant] == "common"
      assert config[:sign_in][:google][:strategy] == Assent.Strategy.Google
      assert config[:sign_in][:microsoft][:strategy] == Assent.Strategy.AzureAD
      assert config[:session][:ttl_days] == 14
      assert config[:session][:remember_me_days] == 60
      assert config[:invitations][:ttl_days] == 7
      assert config[:rls][:enabled] == true
      assert config[:rls][:db_role] == "app_user"
      assert config[:rate_limits] == []
      assert Dwarpal.RateLimit.limit(:sign_in) == {5, :minute}
      assert config[:auth][:sign_in_path] == "/users/log-in"
      assert config[:auth][:signed_in_path] == "/"
      assert config[:auth][:signed_out_path] == "/"
      assert config[:auth][:remember_me_cookie] == "_dwarpal_remember_me"
      assert config[:auth][:secure_cookies] == true

      assert Enum.sort(Keyword.delete(config[:tokens], :jwt)) ==
               Enum.sort(
                 confirm_ttl_days: 7,
                 reset_password_ttl_hours: 24,
                 change_email_ttl_days: 7,
                 access_ttl_minutes: 15,
                 refresh_ttl_days: 30,
                 access_format: :internal,
                 passkey_login_ttl_seconds: 60,
                 two_factor_ttl_seconds: 600
               )

      assert Enum.sort(config[:tokens][:jwt]) ==
               Enum.sort(issuer: "dwarpal", audience: "dwarpal", extra_public_keys: [])

      assert config[:profile][:locales] == ["en-IN", "hi-IN"]
      assert config[:profile][:default_locale] == "en-IN"
      assert config[:profile][:default_time_zone] == "Etc/UTC"
      assert config[:apps] == []
    end

    test "default roles include the standard set with owner as :all" do
      {:ok, config} = Config.validate(@minimal)

      assert Keyword.keys(config[:roles]) == [:owner, :admin, :manager, :member, :viewer]
      assert config[:roles][:owner] == :all
      assert "members:manage" in config[:roles][:admin]
    end

    test "user values override defaults and keep sibling defaults" do
      {:ok, config} =
        Config.validate(repo: MyApp.Repo, workspace: [label: "Organisation"])

      assert config[:workspace][:label] == "Organisation"
      assert config[:workspace][:path_prefix] == "/w"
    end
  end

  describe "validate/1 errors" do
    test "repo is required" do
      assert {:error, %NimbleOptions.ValidationError{} = error} = Config.validate([])
      assert Exception.message(error) =~ ":repo"
    end

    test "unknown keys are rejected" do
      assert {:error, error} = Config.validate(repo: MyApp.Repo, sessoin: [])
      assert Exception.message(error) =~ "sessoin"
    end

    test "wrong value types are rejected" do
      assert {:error, error} = Config.validate(repo: MyApp.Repo, session: [ttl_days: 0])
      assert Exception.message(error) =~ "ttl_days"
    end

    test "password length below the security minimum is rejected" do
      assert {:error, error} =
               Config.validate(repo: MyApp.Repo, sign_in: [password: [min_length: 4]])

      assert Exception.message(error) =~ "at least 8"
    end

    test "path prefix must start with a slash and not end with one" do
      for bad <- ["w", "/", "/w/", ""] do
        assert {:error, _} = Config.validate(repo: MyApp.Repo, workspace: [path_prefix: bad]),
               "expected #{inspect(bad)} to be rejected"
      end

      assert {:ok, _} = Config.validate(repo: MyApp.Repo, workspace: [path_prefix: "/team"])
    end

    test "shared identity mode needs a shared host" do
      assert {:error, error} = Config.validate(repo: MyApp.Repo, identity: [mode: :shared])
      assert Exception.message(error) =~ "shared_host"

      assert {:ok, _} =
               Config.validate(
                 repo: MyApp.Repo,
                 identity: [mode: :shared, shared_host: "accounts.example.com"]
               )
    end

    test "an owner role is required" do
      assert {:error, error} = Config.validate(repo: MyApp.Repo, roles: [admin: []])
      assert Exception.message(error) =~ ":owner"
    end

    test "permissions must look like resource:action" do
      assert {:error, error} =
               Config.validate(repo: MyApp.Repo, roles: [owner: :all, admin: ["manage"]])

      assert Exception.message(error) =~ "resource:action"

      assert {:error, _} =
               Config.validate(repo: MyApp.Repo, roles: [owner: :all, admin: [:manage]])

      assert {:error, _} = Config.validate(repo: MyApp.Repo, roles: [owner: :all, admin: :some])
    end

    test "rate limits must be {count, unit}" do
      assert {:error, _} = Config.validate(repo: MyApp.Repo, rate_limits: [sign_in: 5])

      assert {:error, _} =
               Config.validate(repo: MyApp.Repo, rate_limits: [sign_in: {0, :minute}])

      assert {:error, _} =
               Config.validate(repo: MyApp.Repo, rate_limits: [sign_in: {5, :fortnight}])

      assert {:ok, config} =
               Config.validate(repo: MyApp.Repo, rate_limits: [reset: {2, :hour}])

      assert config[:rate_limits] == [reset: {2, :hour}]
    end

    test "auth paths must be local paths" do
      for bad <- ["users/log-in", "//evil.example", "/\\evil.example", "https://evil.example", 5] do
        assert {:error, _} = Config.validate(repo: MyApp.Repo, auth: [sign_in_path: bad]),
               "expected #{inspect(bad)} to be rejected"
      end

      assert {:ok, _} = Config.validate(repo: MyApp.Repo, auth: [sign_in_path: "/login"])
    end

    test "a mailer needs a sender" do
      assert {:error, error} = Config.validate(repo: MyApp.Repo, mailer: MyApp.Mailer)
      assert Exception.message(error) =~ ":email[:from]"

      assert {:ok, _} =
               Config.validate(
                 repo: MyApp.Repo,
                 mailer: MyApp.Mailer,
                 email: [from: {"MyApp", "no-reply@example.com"}]
               )
    end

    test "the sender must be {name, address}" do
      for bad <- ["a@b.com", {"Name", "no-at-sign"}, {:name, "a@b.com"}] do
        assert {:error, _} = Config.validate(repo: MyApp.Repo, email: [from: bad])
      end
    end

    test "profile defaults must be consistent" do
      assert {:error, error} =
               Config.validate(repo: MyApp.Repo, profile: [default_locale: "fr-FR"])

      assert Exception.message(error) =~ "default_locale"

      assert {:error, error} =
               Config.validate(repo: MyApp.Repo, profile: [default_time_zone: "nowhere"])

      assert Exception.message(error) =~ "default_time_zone"

      assert {:ok, _} =
               Config.validate(
                 repo: MyApp.Repo,
                 profile: [
                   locales: ["en-IN"],
                   default_locale: "en-IN",
                   default_time_zone: "Asia/Kolkata"
                 ]
               )
    end

    test "an enabled provider needs credentials" do
      for provider <- [:google, :microsoft] do
        opts = [repo: MyApp.Repo, sign_in: [{provider, [enabled: true]}]]

        assert {:error, error} = Config.validate(opts)
        assert Exception.message(error) =~ "client_secret"

        assert {:ok, _} =
                 Config.validate([{provider, [client_id: "id", client_secret: "secret"]} | opts])
      end
    end

    test "a disabled provider does not need credentials" do
      assert {:ok, _} = Config.validate(repo: MyApp.Repo, sign_in: [google: [enabled: false]])
    end
  end

  describe "validate!/1" do
    test "returns the config when valid" do
      assert Config.validate!(@minimal)[:repo] == MyApp.Repo
    end

    test "raises an ArgumentError naming the bad key" do
      error = assert_raise ArgumentError, fn -> Config.validate!(repo: MyApp.Repo, nope: 1) end
      assert Exception.message(error) =~ "invalid :dwarpal configuration"
      assert Exception.message(error) =~ "nope"
    end
  end

  describe "load!/1, get/0 and get/1" do
    test "the app booted with the test config" do
      assert Config.get(:repo) == Dwarpal.TestRepo
      assert Config.get([:workspace, :label]) == "Workspace"
      assert is_list(Config.get())
    end

    test "load! raises on invalid config and keeps the previous config" do
      before = Config.get()
      assert_raise ArgumentError, fn -> Config.load!(bogus: true) end
      assert Config.get() == before
    end

    test "load! stores the validated config" do
      original = Config.get()
      on_exit(fn -> Config.load!(original) end)

      Config.load!(repo: MyApp.Repo, workspace: [label: "Studio"])
      assert Config.get([:workspace, :label]) == "Studio"
    end
  end

  test "schema/0 exposes the schema" do
    assert Keyword.has_key?(Config.schema(), :repo)
  end
end
