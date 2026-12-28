defmodule Dwarpal.Web.RoleSwitcher do
  @moduledoc false
  # `Dwarpal.Components.role_switcher/1`. It lives under `web/` because that is
  # the folder an app's stylesheet scans for class names.
  use Phoenix.Component

  import Dwarpal.Web.Translate, only: [gettext: 1]

  def role_switcher(%{current_scope: %{acting_role: role}} = assigns) when is_binary(role) do
    assigns =
      assign(
        assigns,
        :roles,
        Dwarpal.Workspaces.Membership.all_roles(assigns.current_scope.membership)
      )

    ~H"""
    <div id="role_switcher" class="shrink-0">
      <button
        type="button"
        id="role_switcher_button"
        popovertarget="role_switcher_menu"
        aria-haspopup="menu"
        class="inline-flex h-9 cursor-pointer items-center gap-1 whitespace-nowrap rounded-field border border-line px-3 text-sm font-medium text-ink hover:bg-surface-muted"
      >
        <span class="sr-only">{gettext("Role")}: </span>{@current_scope.acting_role}
        <span aria-hidden="true">▾</span>
      </button>
      <div
        id="role_switcher_menu"
        popover
        role="menu"
        aria-labelledby="role_switcher_button"
        class="fixed inset-x-4 top-auto bottom-4 m-0 w-auto rounded-card border border-line bg-surface p-1 text-ink shadow-pop sm:inset-x-auto sm:right-4 sm:top-16 sm:bottom-auto sm:w-56"
      >
        <.link
          :for={role <- @roles}
          id={"switch_role_#{role}"}
          role="menuitem"
          method="post"
          href={
            Dwarpal.Workspaces.path(@current_scope.workspace, "/role?" <> URI.encode_query(role: role))
          }
          aria-current={role == @current_scope.acting_role && "true"}
          class={[
            "block rounded-field px-3 py-2 text-sm hover:bg-surface-muted",
            role == @current_scope.acting_role && "font-semibold"
          ]}
        >
          {role}
        </.link>
      </div>
    </div>
    """
  end

  def role_switcher(assigns), do: ~H""
end
