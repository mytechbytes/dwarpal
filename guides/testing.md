# Testing

Import `Dwarpal.TestHelpers` in your test cases:

```elixir
import Dwarpal.TestHelpers

test "an owner sees the dashboard", %{conn: conn} do
  owner = confirmed_user_fixture()
  workspace = workspace_fixture(owner, %{slug: "acme"})

  {:ok, _lv, html} = conn |> log_in_user(owner) |> live(~p"/w/acme")
  assert html =~ workspace.name
end
```

| Helper | What it does |
| --- | --- |
| `user_fixture/1`, `confirmed_user_fixture/1` | A registered user, optionally with a verified email |
| `workspace_fixture/2` | A workspace with the given owner |
| `membership_fixture/3` | Adds a user to a workspace with roles |
| `workspace_scope/2`, `build_scope/1` | A `Dwarpal.Scope` for contexts |
| `log_in_user/3` | Signs a user in on a test `conn` |
| `extract_user_token/1` | The token from an emailed link |
| `stub_oauth_user/1`, `oauth_claims/1` | Fake a Google or Microsoft sign-in |

## Test isolation against the real role

Row-level security is skipped for superusers and table owners. A test run as the
superuser proves nothing about isolation. In a test that checks it, switch to the
restricted role for the transaction:

```elixir
Repo.query!("SET LOCAL ROLE app_user")

{:ok, rows} =
  Dwarpal.Tenant.transaction(scope_a, fn ->
    Invoice |> Repo.all()      # no workspace filter on purpose
  end)

assert Enum.all?(rows, &(&1.workspace_id == scope_a.workspace.id))
```

Do this for every tenant table. A test that reads another workspace's row by id
and expects `nil` is the one that matters.

## Rate limits and time

Each test that signs in should start with its own address, or the sign-in limit
is shared across tests: build the `conn` with a unique `remote_ip`, or raise the
limits in `config/test.exs`:

```elixir
config :dwarpal, rate_limits: [sign_in: {1000, :minute}, magic_link: {1000, :minute}]
```

Reset the counters between tests with `Dwarpal.RateLimit.ETS.reset/0`.
