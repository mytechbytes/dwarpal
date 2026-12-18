defmodule HostAppWeb.UserLive.EmailLinkRegistrationTest do
  # These change the global Dwarpal config.
  use HostAppWeb.ConnCase, async: false

  alias Dwarpal.Accounts

  defp put_config(overrides) do
    original = Dwarpal.Config.get()
    on_exit(fn -> Dwarpal.Config.load!(original) end)

    merged =
      Keyword.merge(original, overrides, fn _k, a, b ->
        if Keyword.keyword?(a) and Keyword.keyword?(b), do: Keyword.merge(a, b), else: b
      end)

    # The config refuses apps and row-level security without workspaces.
    merged =
      merged
      |> Keyword.delete(:apps)
      |> Keyword.update(:rls, [enabled: false], &Keyword.put(&1, :enabled, false))

    Dwarpal.Config.load!(merged)
  end

  test "an app with workspaces does not offer it", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/users/register")
    refute has_element?(lv, "#register_by_link")
  end

  describe "in an app without workspaces" do
    setup do
      put_config(tenancy: :none)
    end

    test "offers it, and sends a link without asking for a password", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/register")
      assert has_element?(lv, "#register_by_link", "Email me a link instead")

      email = unique_user_email()

      {:ok, _lv, html} =
        lv
        |> form("#registration_form", user: %{"email" => email})
        |> render_submit(%{"mode" => "link"})
        |> follow_redirect(conn, ~p"/users/log-in")

      assert html =~ "We sent a sign-in link to #{email}"

      user = Accounts.get_user_by_email(email)
      assert user.hashed_password == nil
      refute Accounts.confirmed?(user)
    end

    test "the password form still works", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/register")
      email = unique_user_email()

      {:ok, _lv, html} =
        lv
        |> form("#registration_form", user: %{email: email, password: valid_user_password()})
        |> render_submit()
        |> follow_redirect(conn, ~p"/users/log-in")

      assert html =~ "An email was sent to #{email}"
      assert Accounts.get_user_by_email(email).hashed_password
    end

    test "a taken address is an error on the form", %{conn: conn} do
      user = user_fixture()
      {:ok, lv, _html} = live(conn, ~p"/users/register")

      html =
        lv
        |> form("#registration_form", user: %{"email" => user.email})
        |> render_submit(%{"mode" => "link"})

      assert html =~ "has already been taken"
    end
  end

  test "is hidden when magic-link sign-in is off", %{conn: conn} do
    put_config(tenancy: :none, sign_in: [magic_link: [enabled: false]])
    {:ok, lv, _html} = live(conn, ~p"/users/register")
    refute has_element?(lv, "#register_by_link")
  end
end
