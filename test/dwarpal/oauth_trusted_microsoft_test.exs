defmodule Dwarpal.OAuthTrustedMicrosoftTest do
  # Changes the global config.
  use Dwarpal.DataCase, async: false
  @moduletag :capture_log

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, Identities, OAuth}

  @redirect "https://app.test/auth/microsoft/callback"
  @params %{"state" => "fake-state", "code" => "abc"}
  @personal "9188040d-6c67-4c5b-b112-36a3c8acb7d6"
  @work "11111111-2222-3333-4444-555555555555"

  defp started do
    conn =
      :get
      |> Plug.Test.conn("/")
      |> Map.put(:secret_key_base, String.duplicate("s", 64))
      |> Plug.Test.init_test_session(%{})
      |> Phoenix.Controller.fetch_flash([])

    {:ok, conn, _url} = OAuth.authorize(conn, "microsoft", @redirect, [])
    conn
  end

  defp callback, do: OAuth.callback(started(), "microsoft", @params, @redirect)

  defp claims(attrs), do: oauth_claims(Map.put(Map.new(attrs), :email_verified, false))

  describe "by default" do
    test "no Microsoft email is trusted, whatever the tenant" do
      for tid <- [@personal, @work] do
        assert {:ok, %{email_verified: false}} =
                 OAuth.normalize(:microsoft, claims(tid: tid))
      end
    end
  end

  describe "trusted_tenants: [:personal]" do
    setup do
      put_config(sign_in: [microsoft: [trusted_tenants: [:personal]]])
    end

    test "personal accounts are trusted and others are not" do
      assert {:ok, %{email_verified: true}} = OAuth.normalize(:microsoft, claims(tid: @personal))

      assert {:ok, %{email_verified: true}} =
               OAuth.normalize(:microsoft, claims(tid: String.upcase(@personal)))

      assert {:ok, %{email_verified: false}} = OAuth.normalize(:microsoft, claims(tid: @work))
      assert {:ok, %{email_verified: false}} = OAuth.normalize(:microsoft, claims(%{}))
      assert {:ok, %{email_verified: false}} = OAuth.normalize(:microsoft, claims(tid: 5))
    end

    test "Google is not affected" do
      assert {:ok, %{email_verified: false}} =
               OAuth.normalize(:google, %{"sub" => "1", "email" => "a@b.com", "tid" => @personal})
    end

    test "a new person is created already verified" do
      stub_oauth_user(claims(tid: @personal))
      assert {_, {:signed_in, user, :created}} = callback()
      assert Accounts.confirmed?(user)
      assert [%{email_verified: true}] = Identities.list_identities(user)
    end

    test "a person with an account and the same address is signed in to it" do
      user = confirmed_user_fixture()
      stub_oauth_user(claims(tid: @personal, email: user.email))

      assert {_, {:signed_in, found, :linked}} = callback()
      assert found.id == user.id
      assert [%{provider: "microsoft"}] = Identities.list_identities(user)
    end

    test "an untrusted tenant still has to prove the address" do
      user = confirmed_user_fixture()
      stub_oauth_user(claims(tid: @work, email: user.email))

      assert {_, {:needs_link, email}} = callback()
      assert email == user.email
      assert Identities.list_identities(user) == []
    end
  end

  describe "trusted_tenants with a tenant id" do
    setup do
      put_config(sign_in: [microsoft: [trusted_tenants: [@work]]])
    end

    test "only that tenant" do
      assert {:ok, %{email_verified: true}} = OAuth.normalize(:microsoft, claims(tid: @work))
      assert {:ok, %{email_verified: false}} = OAuth.normalize(:microsoft, claims(tid: @personal))
    end
  end

  describe "email_claim" do
    setup do
      put_config(
        sign_in: [microsoft: [trusted_tenants: [:personal], email_claim: "preferred_username"]]
      )
    end

    test "reads the sign-in name, not the email claim" do
      claims =
        claims(tid: @personal, email: "mail@example.com", preferred_username: "upn@example.com")

      assert {:ok, %{email: "upn@example.com", email_verified: true}} =
               OAuth.normalize(:microsoft, claims)
    end

    test "no sign-in name means no email, so nothing is trusted" do
      assert {:ok, %{email: nil, email_verified: false}} =
               OAuth.normalize(:microsoft, claims(tid: @personal))
    end

    test "Google keeps reading the email claim" do
      assert {:ok, %{email: "a@b.com"}} =
               OAuth.normalize(:google, %{
                 "sub" => "1",
                 "email" => "a@b.com",
                 "preferred_username" => "x@y.com"
               })
    end
  end

  test "an unknown value for email_claim is refused" do
    assert_raise ArgumentError, ~r/email_claim/, fn ->
      Dwarpal.Config.load!(
        Keyword.put(Dwarpal.Config.get(), :sign_in, microsoft: [email_claim: "mail"])
      )
    end

    on_exit(fn -> :ok end)
  end
end
