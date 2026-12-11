defmodule Dwarpal.TestHelpers do
  @moduledoc """
  Helpers for testing code built on Dwarpal (HI-05).

  Import it in your test cases:

      import Dwarpal.TestHelpers

      test "shows the dashboard", %{conn: conn} do
        user = confirmed_user_fixture()
        conn = log_in_user(conn, user)
        # ...
      end

  Users, workspaces and memberships are built as the phases that introduce
  them land. Signing in as a role arrives with roles.
  """

  alias Dwarpal.{Accounts, Scope}

  @doc """
  Builds a `Dwarpal.Scope` for tests.

      scope = Dwarpal.TestHelpers.build_scope(permissions: ["invoice:create"])
  """
  @spec build_scope(Enumerable.t()) :: Scope.t()
  def build_scope(attrs \\ []), do: Scope.new(attrs)

  @doc "A unique email address."
  def unique_user_email, do: "user#{System.unique_integer([:positive])}@example.com"

  @doc "A password that satisfies the default length rule."
  def valid_user_password, do: "a-long-valid-password"

  @doc "Attributes for registering a user, with unique values filled in."
  def valid_user_attributes(attrs \\ %{}) do
    Enum.into(attrs, %{email: unique_user_email(), password: valid_user_password()})
  end

  @doc "Registers a user whose email is not yet verified."
  def user_fixture(attrs \\ %{}) do
    {:ok, user} = attrs |> valid_user_attributes() |> Accounts.register_user()
    user
  end

  @doc "Registers a user and marks the email as verified."
  def confirmed_user_fixture(attrs \\ %{}) do
    user = user_fixture(attrs)
    {:ok, user} = user |> Dwarpal.Accounts.User.confirm_changeset() |> repo().update()
    user
  end

  @doc """
  Runs `fun`, which must send one email through a `url_fun`, and returns the
  token from the link.

      token = extract_user_token(&Accounts.deliver_login_instructions(user, &1))
  """
  def extract_user_token(fun) do
    {:ok, email} = fun.(&"[TOKEN]#{&1}[TOKEN]")
    [_, token | _] = String.split(email.text_body, "[TOKEN]")
    token
  end

  @doc """
  Signs the user in for a connection test by putting a session token into the
  test session.
  """
  def log_in_user(conn, user, opts \\ []) do
    token = Accounts.generate_user_session_token(user, opts)

    conn
    |> Plug.Test.init_test_session(%{})
    |> Plug.Conn.put_session(:user_token, token)
  end

  @doc "A unique workspace name."
  def unique_workspace_name, do: "Workspace #{System.unique_integer([:positive])}"

  @doc """
  Creates a workspace owned by `owner` (a verified user, created if omitted).
  Name and slug are unique unless given.
  """
  def workspace_fixture(owner \\ nil, attrs \\ %{}) do
    owner = owner || confirmed_user_fixture()
    name = Map.get(attrs, :name) || Map.get(attrs, "name") || unique_workspace_name()
    attrs = Map.new(attrs, fn {k, v} -> {to_string(k), v} end)

    attrs = Map.merge(%{"name" => name, "slug" => Dwarpal.Workspaces.available_slug(name)}, attrs)
    {:ok, workspace} = Dwarpal.Workspaces.create_workspace(owner, attrs)
    workspace
  end

  @doc """
  Adds `user` to `workspace` with the given roles, without an invitation. For
  setting up tests; real members join through invitations.
  """
  def membership_fixture(workspace, user, roles \\ ["member"]) do
    repo().insert!(%Dwarpal.Workspaces.Membership{
      workspace_id: workspace.id,
      user_id: user.id,
      roles: roles
    })
  end

  @doc "The scope of `user` inside `workspace`, as the request pipeline builds it."
  def workspace_scope(user, workspace) do
    # Reload the slug, since the settings may have changed it.
    slug = Dwarpal.Workspaces.get_workspace(workspace.id).slug
    {:ok, scope} = Dwarpal.Workspaces.load_scope(user, slug)
    scope
  end

  @doc """
  Sets the claims the fake provider (`Dwarpal.Test.FakeStrategy`) returns on
  callback. Pass `{:error, reason}` to simulate a failure, such as the user
  denying access.
  """
  def stub_oauth_user({:error, _} = error), do: Process.put(:dwarpal_fake_oauth_user, error)

  def stub_oauth_user(claims) when is_map(claims),
    do: Process.put(:dwarpal_fake_oauth_user, {:ok, claims})

  @doc "Provider claims for a new user, with a unique subject and email."
  def oauth_claims(attrs \\ %{}) do
    n = System.unique_integer([:positive])

    Map.merge(
      %{
        "sub" => "provider-#{n}",
        "email" => "oauth#{n}@example.com",
        "email_verified" => true,
        "name" => "Provider User #{n}",
        "picture" => "https://example.com/p#{n}.png"
      },
      Map.new(attrs, fn {k, v} -> {to_string(k), v} end)
    )
  end

  defp repo, do: Dwarpal.Config.get(:repo)
end
