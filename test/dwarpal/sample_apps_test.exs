defmodule Dwarpal.SampleAppsTest do
  use ExUnit.Case, async: true

  # A sample app behind on migrations fails its own tests, which this suite does
  # not run. This finds it here.
  for app <- ~w(host_app guestbook notes team_tasks) do
    test "#{app} has every migration its tenancy needs" do
      root = Path.join("examples", unquote(app))

      copied = File.ls!(Path.join(root, "priv/repo/migrations"))
      config = File.read!(Path.join(root, "config/config.exs"))

      tenancy =
        case Regex.run(~r/tenancy: :(\w+)/, config) do
          [_, name] -> String.to_existing_atom(name)
          nil -> :workspaces
        end

      for file <- Dwarpal.Migrations.files(tenancy) do
        name = "dwarpal_" <> Dwarpal.Migrations.slug(file)

        assert Enum.any?(copied, &String.ends_with?(&1, "_#{name}.exs")),
               "#{root} is missing #{name}; run `mix dwarpal.gen.migrations` there"
      end
    end
  end
end
