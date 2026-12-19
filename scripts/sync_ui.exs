# Rewrites the templates in priv/templates/ui from the sample app.
#
#     mix run scripts/sync_ui.exs
#
# Run it after changing a screen, a component or a translation in
# examples/host_app (or the default email wording), then commit the result.
# `mix test` fails while the templates are out of date.

root = File.cwd!()

for entry <- Dwarpal.UI.entries(Dwarpal.UI.all_groups()) do
  source = Path.join(root, entry.source)
  template = Path.join([root, "priv/templates/ui", entry.template])

  File.mkdir_p!(Path.dirname(template))
  File.write!(template, Dwarpal.UI.to_template(entry, File.read!(source)))
end

IO.puts("Wrote #{length(Dwarpal.UI.entries(Dwarpal.UI.all_groups()))} templates.")
