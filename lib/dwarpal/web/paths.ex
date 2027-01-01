defmodule Dwarpal.Web.Paths do
  @moduledoc false
  # `~p` for the screens in the package. It cannot be checked against a router
  # that does not exist yet, but it encodes what is put into a path and adds the
  # endpoint's own prefix, as Phoenix's verified routes do.

  defmacro sigil_p({:<<>>, _meta, parts}, []) do
    parts =
      Enum.map(parts, fn
        {:"::", _, [{{:., _, [Kernel, :to_string]}, _, [expression]}, {:binary, _, _}]} ->
          quote do: {:value, unquote(expression)}

        literal when is_binary(literal) ->
          literal
      end)

    quote do: Dwarpal.Web.Paths.build(unquote(parts))
  end

  # The full address, as `url/1` of verified routes gives.
  def url(path), do: Dwarpal.Config.get(:endpoint).url() <> path

  # To a link that is a path here or a full address on another host
  # (`Dwarpal.Workspaces.link/2`).
  def destination("/" <> _ = path), do: [to: path]
  def destination(url), do: [external: url]

  # As `push_navigate/2`, loading the page afresh when it is on another host.
  def navigate(socket, link) do
    case destination(link) do
      [to: path] -> Phoenix.LiveView.push_navigate(socket, to: path)
      external -> Phoenix.LiveView.redirect(socket, external)
    end
  end

  def build(parts) do
    path = Enum.reduce(parts, "", &append/2)
    Dwarpal.Config.get(:endpoint).path(path)
  end

  defp append({:value, value}, path) do
    cond do
      String.ends_with?(path, "?") and
          (is_list(value) or (is_map(value) and not is_struct(value))) ->
        path <> URI.encode_query(value)

      String.contains?(path, "?") ->
        path <> URI.encode_www_form(Phoenix.Param.to_param(value))

      true ->
        path <> URI.encode(Phoenix.Param.to_param(value), &URI.char_unreserved?/1)
    end
  end

  defp append(literal, path), do: path <> literal
end
