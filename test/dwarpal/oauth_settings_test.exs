defmodule Dwarpal.OAuthSettingsTest do
  # Not async: it writes runtime settings and changes the global config.
  use Dwarpal.DataCase, async: false

  alias Dwarpal.{OAuth, Settings}

  describe "OAuth gating via Dwarpal.Settings" do
    test "a provider is enabled by default: config flag on and credentials present" do
      assert OAuth.enabled?(:google)
      assert OAuth.enabled?(:microsoft)
      assert OAuth.enabled_providers() == [:google, :microsoft]
    end

    test "a runtime override switches a provider off" do
      assert {:ok, false} = Settings.put("sign_in.google", false)

      refute OAuth.enabled?(:google)
      refute :google in OAuth.enabled_providers()
      assert :error = OAuth.parse_provider("google")

      # The other provider is untouched.
      assert OAuth.enabled?(:microsoft)
    end

    test "switching the flag back on re-enables the provider" do
      assert {:ok, false} = Settings.put("sign_in.microsoft", false)
      refute OAuth.enabled?(:microsoft)

      assert {:ok, true} = Settings.put("sign_in.microsoft", true)
      assert OAuth.enabled?(:microsoft)
      assert {:ok, :microsoft} = OAuth.parse_provider("microsoft")
    end

    test "stays off when the credentials are missing, even with the flag on" do
      base = Dwarpal.Config.get()
      on_exit(fn -> Dwarpal.Config.load!(base) end)

      base
      |> Keyword.put(:google, [])
      |> put_in([:sign_in, :google], enabled: false, strategy: base[:sign_in][:google][:strategy])
      |> Dwarpal.Config.load!()

      assert {:ok, true} = Settings.put("sign_in.google", true)
      refute OAuth.enabled?(:google)
      assert :error = OAuth.parse_provider("google")
    end
  end
end
