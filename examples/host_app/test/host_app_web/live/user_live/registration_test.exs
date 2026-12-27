defmodule HostAppWeb.UserLive.RegistrationTest do
  use HostAppWeb.ConnCase, async: true

  alias Dwarpal.Accounts

  test "renders the registration page", %{conn: conn} do
    {:ok, _lv, html} = live(conn, ~p"/users/register")
    assert html =~ "Register for an account"
    assert html =~ "Log in"
  end

  test "says how long a password has to be before anything is typed", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/users/register")
    min = Dwarpal.Config.get([:sign_in, :password, :min_length])

    assert has_element?(lv, "#user_password_hint", "At least #{min} characters.")
    assert has_element?(lv, ~s(input[aria-describedby="user_password_hint"]))
  end

  test "redirects signed-in users away", %{conn: conn} do
    user = confirmed_user_fixture()

    assert {:error, {:redirect, %{to: "/"}}} =
             conn |> log_in_user(user) |> live(~p"/users/register")
  end

  test "validates while typing", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/users/register")

    html =
      lv
      |> element("#registration_form")
      |> render_change(user: %{"email" => "with spaces", "password" => "short"})

    assert html =~ "must have the @ sign and no spaces"
    assert html =~ "should be at least 12 character(s)"
  end

  test "registers, sends a confirmation email and goes to log in", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/users/register")
    email = unique_user_email()

    {:ok, _lv, html} =
      lv
      |> form("#registration_form", user: %{email: email, password: valid_user_password()})
      |> render_submit()
      |> follow_redirect(conn, ~p"/users/log-in")

    assert html =~ "please follow the link in it to confirm your account"
    user = Accounts.get_user_by_email(email)
    refute Accounts.confirmed?(user)

    assert_received {:email, %{to: [{"", ^email}], subject: "Confirm your email address"}}
  end

  test "rejects an email that is already taken", %{conn: conn} do
    %{email: email} = user_fixture()
    {:ok, lv, _html} = live(conn, ~p"/users/register")

    html =
      lv
      |> form("#registration_form", user: %{email: email, password: valid_user_password()})
      |> render_submit()

    assert html =~ "has already been taken"
  end
end

defmodule HostAppWeb.UserLive.RegistrationMailFailureTest do
  use HostAppWeb.ConnCase, async: false

  alias Dwarpal.Accounts

  defmodule FailingMailer do
    def deliver(_email), do: {:error, :mailer_down}
  end

  setup do
    original = Dwarpal.Config.get()
    on_exit(fn -> Dwarpal.Config.load!(original) end)
    Dwarpal.Config.load!(Keyword.put(original, :mailer, FailingMailer))
  end

  @tag :capture_log
  test "keeps the account and offers the confirmation email again", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/users/register")
    email = unique_user_email()

    {:ok, _lv, html} =
      lv
      |> form("#registration_form", user: %{email: email, password: valid_user_password()})
      |> render_submit()
      |> follow_redirect(conn, ~p"/users/confirm")

    assert html =~ "we could not send the confirmation email"
    assert Accounts.get_user_by_email(email)
  end
end
