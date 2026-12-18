defmodule @@WEB_MODULE@@.UserLive.MagicLink do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.Accounts

  def render(assigns) do
    ~H"""
    <@@WEB_MODULE@@.AuthComponents.auth_page
      flash={@flash}
      headline={gettext("One sign-in for every workspace you belong to.")}
    >
      <div class="space-y-4">
        <div>
          <.header>{gettext("Welcome %{email}", email: @email)}</.header>
        </div>

        <%!-- A button, not an automatic sign-in: mail scanners that open links
              would otherwise use up the single-use link. --%>
        <.form for={@form} id="magic_link_form" action={~p"/users/log-in"}>
          <input type="hidden" name={@form[:token].name} value={@form[:token].value} />
          <.input field={@form[:remember_me]} type="checkbox" label={gettext("Keep me logged in")} />
          <.button variant="primary" class="w-full">{gettext("Log in")}</.button>
        </.form>
      </div>
    </@@WEB_MODULE@@.AuthComponents.auth_page>
    """
  end

  def mount(%{"token" => token}, _session, socket) do
    if user = Accounts.get_user_by_magic_link_token(token) do
      {:ok, assign(socket, email: user.email, form: to_form(%{"token" => token}, as: "user"))}
    else
      {:ok,
       socket
       |> put_flash(:error, gettext("The link is invalid or it has expired."))
       |> push_navigate(to: ~p"/users/log-in")}
    end
  end
end
