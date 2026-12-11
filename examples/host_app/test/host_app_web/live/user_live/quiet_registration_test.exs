defmodule HostAppWeb.UserLive.QuietRegistrationTest do
  # These change the global Dwarpal config.
  use HostAppWeb.ConnCase, async: false

  alias Dwarpal.Accounts

  defmodule Gate do
    @behaviour Dwarpal.Captcha
    @impl true
    def verify(token, _context), do: if(token == "human", do: :ok, else: {:error, :bad})
  end

  defp put_config(overrides) do
    original = Dwarpal.Config.get()
    on_exit(fn -> Dwarpal.Config.load!(original) end)

    merged =
      Keyword.merge(original, overrides, fn _k, a, b ->
        if Keyword.keyword?(a) and Keyword.keyword?(b), do: Keyword.merge(a, b), else: b
      end)

    Dwarpal.Config.load!(merged)
  end

  defp submit(lv, email, extra \\ %{}) do
    lv
    |> form("#registration_form", user: %{"email" => email, "password" => "a long enough one 1"})
    |> render_submit(extra)
  end

  describe "quiet registration" do
    setup do
      put_config(sign_in: [registration: [quiet: true]])
    end

    test "a new address and a known one get the same answer", %{conn: conn} do
      known = confirmed_user_fixture()

      for email <- [unique_user_email(), known.email] do
        {:ok, lv, _html} = live(conn, ~p"/users/register")
        submit(lv, email)
        {path, flash} = assert_redirect(lv)
        assert path == "/users/log-in"
        assert flash["info"] =~ "An email was sent to #{email}"
      end

      assert Accounts.get_user_by_email(known.email).hashed_password == known.hashed_password
    end

    test "the person with the account is sent a sign-in link", %{conn: conn} do
      known = confirmed_user_fixture()
      {:ok, lv, _html} = live(conn, ~p"/users/register")
      submit(lv, known.email)

      assert_received {:email, %{to: [{_, to}], subject: "Your sign-in link"}}
      assert to == known.email
    end
  end

  describe "the captcha" do
    setup do
      put_config(captcha: [module: Gate, param: "captcha_token"])
    end

    test "registration needs it", %{conn: conn} do
      email = unique_user_email()
      {:ok, lv, _html} = live(conn, ~p"/users/register")

      html = submit(lv, email)
      assert html =~ "Please complete the check and try again."
      assert Accounts.get_user_by_email(email) == nil

      submit(lv, email, %{"captcha_token" => "human"})
      assert_redirect(lv)
      assert Accounts.get_user_by_email(email)
    end

    test "signing in needs it", %{conn: conn} do
      user = confirmed_user_fixture()
      params = %{"user" => %{"email" => user.email, "password" => valid_user_password()}}

      conn1 = post(conn, ~p"/users/log-in", params)
      assert redirected_to(conn1) == ~p"/users/log-in"
      assert Phoenix.Flash.get(conn1.assigns.flash, :error) =~ "complete the check"

      conn2 = post(conn, ~p"/users/log-in", Map.put(params, "captcha_token", "human"))
      assert get_session(conn2, :user_token)
    end
  end
end
