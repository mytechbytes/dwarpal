defmodule @@WEB_MODULE@@.WorkspaceLive.DepartmentForm do
  @moduledoc "The page to create a department, or to rename or move one."
  use @@WEB_MODULE@@, :live_view

  # Needs departments:manage; a user demoted while the page is open is sent away.
  on_mount({Dwarpal.Auth.LiveHooks, {:require_permission, "departments:manage"}})

  alias Dwarpal.{Departments, Workspaces}
  alias Dwarpal.Departments.Department

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-2xl space-y-5">
        <.header>
          {if @live_action == :new, do: gettext("New department"), else: gettext("Edit department")}
          <:subtitle>
            {gettext("Departments can sit inside other departments, up to %{levels} levels deep.",
              levels: Departments.max_depth()
            )}
          </:subtitle>
          <:actions>
            <.link navigate={departments_path(@current_scope)} class={button_class(nil)}>
              {gettext("Back to departments")}
            </.link>
          </:actions>
        </.header>

        <.alert :if={not Departments.enabled?()} kind="warning" id="departments_unavailable">
          {gettext("Departments are not switched on for this application.")}
        </.alert>

        <.card :if={Departments.enabled?()}>
          <.form for={@form} id="department_form" phx-submit="save" class="space-y-5">
            <.input
              field={@form[:name]}
              type="text"
              label={gettext("Name")}
              required
              phx-mounted={JS.focus()}
            />
            <.input
              field={@form[:code]}
              type="text"
              label={gettext("Code")}
              placeholder={gettext("Optional, such as ENG")}
            />
            <.input
              field={@form[:parent_id]}
              type="select"
              label={gettext("Inside")}
              prompt={gettext("Top level")}
              options={@parents}
            />
            <div class="flex justify-end gap-2">
              <.link navigate={departments_path(@current_scope)} class={button_class(nil)}>
                {gettext("Cancel")}
              </.link>
              <button type="submit" class={button_class("primary")} id="save_department">
                {gettext("Save")}
              </button>
            </div>
          </.form>
        </.card>
      </div>
    </Layouts.app>
    """
  end

  def mount(params, _session, socket) do
    scope = socket.assigns.current_scope

    case fetch(socket.assigns.live_action, scope, params) do
      {:ok, department} ->
        {:ok,
         socket
         |> assign(department: department, parents: parent_options(scope, department))
         |> assign_form(Department.changeset(department, %{}))}

      :error ->
        {:ok,
         socket
         |> put_flash(:error, gettext("That department no longer exists."))
         |> push_navigate(to: departments_path(scope))}
    end
  end

  def handle_event("save", %{"department" => params}, socket) do
    scope = socket.assigns.current_scope
    department = socket.assigns.department

    result =
      case socket.assigns.live_action do
        :new -> Departments.create(scope, params)
        :edit -> save_changes(scope, department, params)
      end

    case result do
      {:ok, saved} ->
        {:noreply,
         socket
         |> put_flash(:info, saved_message(socket.assigns.live_action))
         |> push_navigate(to: Workspaces.path(scope.workspace, "/departments/#{saved.id}"))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign_form(socket, %{changeset | action: :validate})}

      {:error, reason} ->
        {:noreply,
         socket
         |> assign_form(Department.changeset(department, params))
         |> put_flash(:error, message(reason))}
    end
  end

  # A rename and a move are two steps in Dwarpal; the form does both.
  defp save_changes(scope, department, params) do
    with {:ok, updated} <-
           Departments.update(scope, department.id, Map.take(params, ["name", "code"])) do
      new_parent = blank_to_nil(params["parent_id"])

      if new_parent == department.parent_id,
        do: {:ok, updated},
        else: Departments.move(scope, department.id, new_parent)
    end
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp assign_form(socket, changeset),
    do: assign(socket, form: to_form(changeset, as: :department))

  defp fetch(:new, _scope, _params), do: {:ok, %Department{}}

  defp fetch(:edit, scope, %{"id" => id}) do
    case Departments.get(scope, id) do
      {:ok, department} -> {:ok, department}
      {:error, _} -> :error
    end
  end

  # Every active department a department could sit in: not itself, nothing
  # below it, and nothing so deep that the department and what it holds would
  # pass the depth limit. Indented to show the tree.
  defp parent_options(scope, department) do
    tree = Departments.tree(scope)
    own = if department.id, do: find(tree, department.id)
    height = if own, do: height(own), else: 1
    skip = if own, do: MapSet.new(ids(own)), else: MapSet.new()

    options(tree, 1, height, skip, [])
  end

  defp options(nodes, depth, height, skip, acc) do
    Enum.reduce(nodes, acc, fn %{department: department, children: children}, acc ->
      cond do
        MapSet.member?(skip, department.id) ->
          acc

        depth + height > Departments.max_depth() ->
          acc

        true ->
          label = String.duplicate("— ", depth - 1) <> department.name
          options(children, depth + 1, height, skip, acc ++ [{label, department.id}])
      end
    end)
  end

  defp find(nodes, id) do
    Enum.find_value(nodes, fn %{department: d, children: children} = node ->
      if d.id == id, do: node, else: find(children, id)
    end)
  end

  defp ids(%{department: d, children: children}), do: [d.id | Enum.flat_map(children, &ids/1)]

  defp height(%{children: []}), do: 1
  defp height(%{children: children}), do: 1 + (children |> Enum.map(&height/1) |> Enum.max())

  defp saved_message(:new), do: gettext("Department created.")
  defp saved_message(:edit), do: gettext("Department saved.")

  defp departments_path(scope), do: Workspaces.path(scope.workspace, "/departments")

  defp message(:forbidden), do: gettext("You cannot manage departments.")
  defp message(:disabled), do: gettext("Departments are turned off.")
  defp message(:not_found), do: gettext("That department no longer exists.")
  defp message(:cycle), do: gettext("A department cannot go inside itself or one of its own.")
  defp message(:too_deep), do: gettext("That would make the tree too deep.")
  defp message(:archived), do: gettext("That department is archived.")
  defp message(_other), do: gettext("Something went wrong.")
end
