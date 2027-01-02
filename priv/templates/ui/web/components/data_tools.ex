defmodule @@WEB_MODULE@@.DataTools do
  @moduledoc false
  # The Export and Import buttons of the list screens.

  use @@WEB_MODULE@@, :html

  alias Dwarpal.DataTransfer
  alias @@WEB_MODULE@@.ListParams

  @doc """
  A button listing the formats a list can be downloaded in, shown to those who
  may export it. `path` is the list's export address and `query` the search,
  filters and sort now in force.
  """
  attr(:scope, :any, required: true)
  attr(:list, :string, required: true, doc: "The list's name in `Dwarpal.DataTransfer`.")
  attr(:path, :string, required: true)
  attr(:query, :map, default: %{})

  def export_menu(assigns) do
    ~H"""
    <div :if={DataTransfer.can_export?(@scope, @list)} class="inline-block">
      <button
        type="button"
        id={"export_#{@list}"}
        class={button_class("outline")}
        aria-haspopup="menu"
        popovertarget={"export_#{@list}_menu"}
      >
        <.icon name="hero-arrow-down-tray" class="size-4" />
        {gettext("Export")}
      </button>
      <div
        id={"export_#{@list}_menu"}
        popover
        role="menu"
        class="fixed inset-x-4 top-auto bottom-4 m-0 w-auto rounded-card border border-line bg-surface p-1 text-ink shadow-pop sm:inset-x-auto sm:right-4 sm:w-56"
      >
        <a
          :for={format <- DataTransfer.formats(@list)}
          role="menuitem"
          id={"export_#{@list}_#{format}"}
          href={ListParams.path(@path, download_query(@query, format))}
          download
          class="flex w-full items-center rounded-field px-3 py-2 text-sm hover:bg-surface-muted"
        >
          {format_label(format)}
        </a>
      </div>
    </div>
    """
  end

  # The page is a matter of the screen, not of the file.
  defp download_query(query, format) do
    query
    |> Map.new(fn {key, value} -> {to_string(key), value} end)
    |> Map.delete("page")
    |> Map.put("format", Atom.to_string(format))
  end

  defp format_label(:xlsx), do: gettext("Excel (.xlsx)")
  defp format_label(:csv), do: gettext("CSV (.csv)")
  defp format_label(:pdf), do: gettext("PDF (.pdf)")
  defp format_label(:txt), do: gettext("Text (.txt)")
end
