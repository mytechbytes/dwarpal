defmodule Mix.Tasks.Dwarpal.Config.CheckTest do
  use ExUnit.Case, async: true

  alias Mix.Tasks.Dwarpal.Config.Check

  describe "format_config/1" do
    test "masks secret string values but leaves ids and groups visible" do
      config = [
        tenancy: :none,
        sign_in: [password: [min_length: 12]],
        google: [client_id: "pub-id", client_secret: "shhh"],
        storage: [secret_access_key: "akia-secret"]
      ]

      out = Check.format_config(config)

      assert out =~ "Dwarpal configuration (effective)"
      assert out =~ ~s(client_id: "pub-id")
      assert out =~ ~s(client_secret: "***")
      assert out =~ ~s(secret_access_key: "***")
      # The password group is a keyword list, not a secret, so it stays.
      assert out =~ "min_length: 12"
      refute out =~ "shhh"
      refute out =~ "akia-secret"
    end
  end

  describe "format_settings/1" do
    test "shows each value and whether it is an override or the default" do
      describe = [
        %{key: "audit.store_ip", value: true, default: true, overridden?: false},
        %{key: "sign_in.google", value: false, default: true, overridden?: true}
      ]

      out = Check.format_settings(describe)

      assert out =~ "Runtime settings (Dwarpal.Settings)"
      assert out =~ "audit.store_ip"
      assert out =~ "(default)"
      assert out =~ "sign_in.google"
      assert out =~ "(override; default true)"
    end
  end
end
