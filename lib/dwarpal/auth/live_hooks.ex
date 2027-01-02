defmodule Dwarpal.Auth.LiveHooks do
  @moduledoc """
  LiveView `on_mount` hooks for authentication.

      live_session :authenticated,
        on_mount: [{Dwarpal.Auth.LiveHooks, :require_authenticated}] do
        live "/settings", SettingsLive
      end

  Hooks:

    * `:set_locale` - sets the Gettext language of the page from the user's
      saved locale or the one `Dwarpal.Locale` kept in the session. Put it
      after `:mount_current_scope` or `:require_authenticated`, which assign the user.
    * `:mount_current_scope` - assigns `:current_scope`, possibly anonymous.
      While an operator is viewing as someone else (`Dwarpal.Impersonation`),
      an open page is reloaded to `auth.signed_in_path` when that time runs out.
      With `config :dwarpal, pubsub: ...` set, it also is when they stop viewing
      in another tab, lose the permission to view as others, or impersonation is
      turned off. The other hooks that assign the scope do the same.
    * `:require_authenticated` - as above, and redirects signed-out visitors
      to the sign-in page.
    * `:redirect_if_authenticated` - redirects signed-in users to
      `auth.signed_in_path`.
    * `:require_workspace` - for routes under `/w/:slug`. Needs a signed-in
      user (use it after `:require_authenticated`). Replaces `:current_scope`
      with one that has the workspace, membership and permissions. A workspace
      that does not exist, or that the user does not belong to, gives a 404.
      When `config :dwarpal, pubsub: MyApp.PubSub` is set, an open page also
      follows role changes, including changes to custom roles: the scope is
      reloaded, and a user who is removed,
      or who no longer passes a `:require_permission` guard, is sent away.
    * `{:require_permission, "invoice:create"}` - the user needs this workspace
      permission, or the page gives a 403. Use it after `:require_workspace`.
    * `{:require_app, :gst}` - the app must be switched on in the workspace
      (AP-02), or the page raises `Dwarpal.Apps.NotEnabledError` (a 403 naming
      the app). Use it after `:require_workspace`. An open page also follows the
      app being switched off.
    * `{:require_platform_permission, "platform_users:read"}` - the same for a
      platform permission (RP-06).

  The permission hooks are written as a tuple:

      on_mount: [
        {Dwarpal.Auth.LiveHooks, :require_authenticated},
        {Dwarpal.Auth.LiveHooks, :require_workspace},
        {Dwarpal.Auth.LiveHooks, {:require_permission, "settings:edit"}}
      ]
  """

  import Phoenix.Component
  import Phoenix.LiveView

  alias Dwarpal.{Accounts, Events, ForbiddenError, Scope, Workspaces}
  alias Dwarpal.Workspaces.{NotFoundError, Resolver}

  @viewing_as "Not available while viewing as someone else."
  @view_ran_out "Your time viewing as someone else ran out."
  @view_stopped "You are no longer viewing as someone else."
  @view_turned_off "Viewing as someone else was turned off."
  # Time for the tab that stopped viewing to store its new session cookie.
  @cookie_settle_ms 1_000

  def on_mount(:set_locale, _params, session, socket) do
    scope = socket.assigns[:current_scope]
    user = scope && scope.user
    locale = Dwarpal.Locale.from_session(user, session)
    Dwarpal.Locale.set(locale)
    {:cont, socket |> assign(:locale, locale) |> watch_notifications() |> watch_features()}
  end

  def on_mount(:mount_current_scope, _params, session, socket) do
    {:cont, mount_current_scope(socket, session)}
  end

  def on_mount(:require_authenticated, _params, session, socket) do
    socket = mount_current_scope(socket, session)

    if Scope.signed_in?(socket.assigns.current_scope) do
      {:cont, socket}
    else
      socket =
        socket
        |> put_flash(:error, "You must log in to access this page.")
        |> redirect(to: Dwarpal.Config.get([:auth, :sign_in_path]))

      {:halt, socket}
    end
  end

  def on_mount(:redirect_if_authenticated, _params, session, socket) do
    socket = mount_current_scope(socket, session)

    if Scope.signed_in?(socket.assigns.current_scope) do
      {:halt, redirect(socket, to: Dwarpal.Config.get([:auth, :signed_in_path]))}
    else
      {:cont, socket}
    end
  end

  def on_mount(:require_workspace, params, _session, socket),
    do: require_workspace(socket, params, [])

  # `resolver: Module` uses another resolver than the app's (see
  # `Dwarpal.Workspaces.Resolver`).
  def on_mount({:require_workspace, opts}, params, _session, socket),
    do: require_workspace(socket, params, opts)

  def on_mount({:require_permission, permission}, _params, _session, socket),
    do: guard(socket, {:workspace, permission})

  def on_mount({:require_app, app}, _params, _session, socket), do: guard(socket, {:app, app})

  # AP-07, for a page that writes: a read-only workspace is sent home, and a
  # page already open stops taking events. `{:require_writable, allow: [...]}`
  # names events that only read, such as a search.
  def on_mount(:require_writable, params, session, socket),
    do: on_mount({:require_writable, []}, params, session, socket)

  def on_mount({:require_writable, opts}, _params, _session, socket) do
    scope = socket.assigns.current_scope

    if Dwarpal.Plans.writable?(scope) do
      {:cont,
       attach_hook(socket, :dwarpal_writable, :handle_event, &writable_event(&1, &2, &3, opts))}
    else
      {:halt,
       socket
       |> put_flash(:error, "This workspace is read-only.")
       |> redirect(to: Workspaces.path(scope.workspace))}
    end
  end

  # SE-13. `{:require_recent_auth, 15}` guards the page and its events.
  # `{:require_recent_auth, events: ["delete"]}` guards only those events.
  # `builtin: true` asks for proof only with `reauth: [enabled: true]`, but
  # refuses an operator viewing as someone else either way.
  def on_mount(:require_recent_auth, params, session, socket),
    do: on_mount({:require_recent_auth, []}, params, session, socket)

  def on_mount({:require_recent_auth, minutes}, params, session, socket)
      when is_integer(minutes),
      do: on_mount({:require_recent_auth, minutes: minutes}, params, session, socket)

  def on_mount({:require_recent_auth, opts}, _params, _session, socket) do
    if opts[:builtin] && not Dwarpal.Config.get([:reauth, :enabled]) do
      refuse_impersonator(socket, opts)
    else
      socket =
        attach_hook(socket, {:dwarpal_reauth_uri, opts}, :handle_params, fn _, uri, socket ->
          {:cont, assign(socket, :dwarpal_path, path_of(uri))}
        end)

      socket =
        attach_hook(socket, :dwarpal_reauth, :handle_event, &reauth_event(&1, &2, &3, opts))

      scope = socket.assigns.current_scope

      cond do
        opts[:events] || Dwarpal.Reauth.recent?(scope.user, opts[:minutes]) -> {:cont, socket}
        Scope.impersonating?(scope) -> {:halt, away(socket, @viewing_as)}
        true -> {:halt, redirect(socket, to: Dwarpal.Reauth.path(opts[:return_to]))}
      end
    end
  end

  # FF-05: 404 when the flag is off for this page's workspace.
  def on_mount({:require_feature, {flag, opts}}, _params, _session, socket) do
    cond do
      Dwarpal.Features.enabled?(flag, socket.assigns[:current_scope]) ->
        {:cont,
         assign(socket, :dwarpal_features, [flag | socket.assigns[:dwarpal_features] || []])}

      path = opts[:redirect] ->
        socket = put_flash(socket, :error, Dwarpal.Features.off_message(opts))
        {:halt, redirect(socket, to: path)}

      true ->
        raise NotFoundError
    end
  end

  def on_mount({:require_feature, flag}, params, session, socket),
    do: on_mount({:require_feature, {flag, []}}, params, session, socket)

  def on_mount({:require_platform_permission, permission}, _params, _session, socket),
    do: guard(socket, {:platform, permission})

  defp require_workspace(socket, params, opts) do
    scope = socket.assigns[:current_scope] || Scope.new()

    if Scope.signed_in?(scope) do
      host = if match?(%URI{}, socket.host_uri), do: socket.host_uri.host
      request = %{params: if(is_map(params), do: params, else: %{}), host: host, path: nil}

      case Resolver.resolve(Resolver.current(opts), request, scope.user) do
        # The plug already loaded this workspace for the first, dead render.
        {:ok, slug} ->
          if scope.workspace && scope.workspace.slug == slug,
            do: require_second_factor(socket),
            else: load_workspace(socket, scope.user, slug)

        :none ->
          raise NotFoundError
      end
    else
      {:halt, redirect(socket, to: Dwarpal.Config.get([:auth, :sign_in_path]))}
    end
  end

  defp impersonator(socket) do
    case socket.assigns[:current_scope] do
      %Scope{impersonator: impersonator} -> impersonator
      _ -> nil
    end
  end

  # SE-07: sent to set it up until they have.
  defp require_second_factor(socket) do
    case Dwarpal.TwoFactorPolicy.check(socket.assigns.current_scope) do
      :enroll ->
        {:halt,
         socket
         |> put_flash(:error, "Set up two-factor authentication to continue.")
         |> redirect(to: Dwarpal.Config.get([:two_factor, :setup_path]))}

      _ ->
        {:cont, watch_membership(socket)}
    end
  end

  # Raises a 403 when the permission is missing. The guard is remembered, so it
  # can be checked again if the user's roles change while the page is open.
  defp guard(socket, {kind, permission} = guard) do
    scope = socket.assigns[:current_scope] || Scope.new()

    cond do
      not Scope.signed_in?(scope) ->
        {:halt, redirect(socket, to: Dwarpal.Config.get([:auth, :sign_in_path]))}

      kind == :platform and Dwarpal.TwoFactorPolicy.check(scope) == :enroll ->
        {:halt, redirect(socket, to: Dwarpal.Config.get([:two_factor, :setup_path]))}

      allowed?(scope, guard) ->
        {:cont, assign(socket, :dwarpal_guards, [guard | socket.assigns[:dwarpal_guards] || []])}

      kind == :app ->
        Dwarpal.Apps.require!(scope, permission)

      true ->
        Dwarpal.Telemetry.permission_denied(scope, permission)
        raise ForbiddenError, permission: permission
    end
  end

  defp allowed?(scope, {:workspace, permission}), do: Dwarpal.can?(scope, permission)
  defp allowed?(scope, {:platform, permission}), do: Dwarpal.platform_can?(scope, permission)
  defp allowed?(scope, {:app, app}), do: Dwarpal.Apps.enabled?(scope, app)

  # Follows changes to this user's membership while the page is open.
  defp watch_membership(socket) do
    workspace = socket.assigns.current_scope.workspace

    if connected?(socket) and Dwarpal.Config.get(:pubsub) do
      Events.subscribe(workspace.id)
      attach_hook(socket, :dwarpal_membership, :handle_info, &handle_membership/2)
    else
      socket
    end
  end

  defp reauth_event(event, _params, socket, opts) do
    guarded? = is_nil(opts[:events]) or event in opts[:events]
    scope = socket.assigns.current_scope

    cond do
      not guarded? ->
        {:cont, socket}

      Scope.impersonating?(scope) ->
        {:halt, put_flash(socket, :error, @viewing_as)}

      # Read the session again, so a proof given in another tab counts.
      Dwarpal.Reauth.recent?(Dwarpal.Reauth.refresh(scope.user), opts[:minutes]) ->
        {:cont, socket}

      true ->
        {:halt, redirect(socket, to: Dwarpal.Reauth.path(socket.assigns[:dwarpal_path]))}
    end
  end

  defp path_of(uri) do
    case URI.parse(uri) do
      %URI{path: path, query: nil} -> path
      %URI{path: path, query: query} -> path <> "?" <> query
    end
  end

  defp writable_event(event, _params, socket, opts) do
    if event in (opts[:allow] || []) or Dwarpal.Plans.writable?(socket.assigns.current_scope),
      do: {:cont, socket},
      else: {:halt, put_flash(socket, :error, "This workspace is read-only.")}
  end

  # An open page follows a flag being switched: its links are drawn again, and a
  # page whose own flag went off is left.
  defp watch_features(socket) do
    server = Dwarpal.Config.get(:pubsub)

    if server && Dwarpal.Features.flags() != [] && Phoenix.LiveView.connected?(socket) do
      Phoenix.PubSub.subscribe(server, Dwarpal.Features.topic())
      attach_hook(socket, :dwarpal_features, :handle_info, &handle_features/2)
    else
      socket
    end
  end

  defp handle_features({:dwarpal, :features_changed}, socket) do
    # The cache on this node may not have heard yet.
    Dwarpal.Features.reset()
    scope = socket.assigns[:current_scope]
    required = socket.assigns[:dwarpal_features] || []

    cond do
      not Enum.all?(required, &Dwarpal.Features.enabled?(&1, scope)) ->
        {:halt, away(socket, "That feature was switched off.")}

      scope ->
        revision = scope.features_revision + 1
        {:halt, assign(socket, :current_scope, %{scope | features_revision: revision})}

      true ->
        {:halt, socket}
    end
  end

  defp handle_features(_message, socket), do: {:cont, socket}

  # The unread count in the header, kept live over PubSub (NT-07). This hook runs
  # with `:set_locale`, which every generated live session mounts last.
  defp watch_notifications(socket) do
    scope = socket.assigns[:current_scope]

    if Dwarpal.Notifications.enabled?() && scope && scope.user do
      socket = count_unread(socket)

      if Phoenix.LiveView.connected?(socket) do
        Dwarpal.Notifications.subscribe(scope.user.id)
        attach_hook(socket, :dwarpal_notifications, :handle_info, &handle_notifications/2)
      else
        socket
      end
    else
      socket
    end
  end

  defp count_unread(socket) do
    scope = socket.assigns.current_scope

    if Dwarpal.Notifications.enabled?() do
      count = Dwarpal.Notifications.unread_count(scope.user)
      assign(socket, :current_scope, %{scope | unread_notifications: count})
    else
      socket
    end
  end

  # Passed on, so a page listing notifications can reload. A page that does not
  # handle it must not see it, or it would crash.
  defp handle_notifications({:dwarpal, :notifications_changed, _}, socket) do
    socket = count_unread(socket)

    if function_exported?(socket.view, :handle_info, 2),
      do: {:cont, socket},
      else: {:halt, socket}
  end

  defp handle_notifications(_message, socket), do: {:cont, socket}

  defp handle_membership({:dwarpal, :membership_changed, event}, socket) do
    %{user: user, workspace: workspace} = scope = socket.assigns.current_scope

    if event.user_id == user.id and event.workspace_id == workspace.id do
      {:halt, refresh_membership(socket, scope, event.change)}
    else
      {:cont, socket}
    end
  end

  # An app was switched on or off: reload the scope, so its permissions and
  # links follow, and send the user away from a page whose app is now off.
  defp handle_membership({:dwarpal, :apps_changed, %{workspace_id: id}}, socket) do
    %{user: user, workspace: workspace} = socket.assigns.current_scope

    if id == workspace.id do
      {:halt, reload_scope(socket, user, workspace, "That app was switched off.")}
    else
      {:cont, socket}
    end
  end

  # A custom role was changed: reload the scope, as the user may hold it. Kept
  # from the view, which may have no clause for it.
  defp handle_membership({:dwarpal, :roles_changed, %{workspace_id: id}}, socket) do
    %{user: user, workspace: workspace} = socket.assigns.current_scope

    if id == workspace.id do
      {:halt, reload_scope(socket, user, workspace, "You no longer have access to that page.")}
    else
      {:cont, socket}
    end
  end

  defp handle_membership(_message, socket), do: {:cont, socket}

  defp refresh_membership(socket, _scope, change) when change in [:removed, :left] do
    away(socket, "You are no longer a member of this workspace.")
  end

  defp refresh_membership(socket, _scope, :disabled) do
    away(socket, "Your access to this workspace was switched off.")
  end

  defp refresh_membership(socket, %{user: user, workspace: workspace}, :roles),
    do: reload_scope(socket, user, workspace, "You no longer have access to that page.")

  defp reload_scope(socket, user, workspace, denied_message) do
    case Workspaces.load_scope(user, workspace.slug) do
      {:ok, %Scope{} = scope} ->
        # `load_scope/2` knows nothing of what this page's scope was given at mount.
        %{impersonator: impersonator, features_revision: revision} = socket.assigns.current_scope
        scope = %{scope | user: user, impersonator: impersonator, features_revision: revision}
        socket = socket |> assign(:current_scope, scope) |> count_unread()
        guards = socket.assigns[:dwarpal_guards] || []

        if Enum.all?(guards, &allowed?(scope, &1)) do
          socket
        else
          socket
          |> put_flash(:error, denied_message)
          |> push_navigate(to: Workspaces.path(scope.workspace))
        end

      _gone ->
        away(socket, "You are no longer a member of this workspace.")
    end
  end

  defp refuse_impersonator(socket, opts) do
    scope = socket.assigns[:current_scope]

    cond do
      is_nil(scope) or not Scope.impersonating?(scope) ->
        {:cont, socket}

      is_nil(opts[:events]) ->
        {:halt, away(socket, @viewing_as)}

      true ->
        guard = fn event, _params, socket ->
          if event in opts[:events],
            do: {:halt, put_flash(socket, :error, @viewing_as)},
            else: {:cont, socket}
        end

        {:cont, attach_hook(socket, :dwarpal_reauth, :handle_event, guard)}
    end
  end

  defp away(socket, message) do
    socket
    |> put_flash(:error, message)
    |> push_navigate(to: Dwarpal.Config.get([:auth, :signed_in_path]))
  end

  defp load_workspace(socket, user, slug) do
    case Workspaces.load_scope(user, slug) do
      {:ok, %Scope{} = scope} ->
        if Dwarpal.Workspaces.Workspace.suspended?(scope.workspace),
          do: raise(Dwarpal.Workspaces.SuspendedError)

        user = Workspaces.touch_last_used(user, scope.workspace)
        scope = %{scope | user: user, impersonator: impersonator(socket)}
        require_second_factor(assign(socket, :current_scope, scope))

      {:redirect, new_slug} ->
        {:halt, redirect(socket, Dwarpal.Workspaces.Destination.to(Workspaces.link(new_slug)))}

      :error ->
        if Workspaces.sso_restricted?(user, slug),
          do: raise(Dwarpal.Workspaces.SsoSessionError),
          else: raise(NotFoundError)
    end
  end

  defp mount_current_scope(socket, session) do
    socket
    |> assign_new(:current_scope, fn ->
      user =
        with token when is_binary(token) <- session["user_token"] do
          Accounts.get_user_by_session_token(token)
        end

      # Overlay an active impersonation (AD-03), so a LiveView sees the app as
      # the person being viewed, just as the plug does for a controller.
      Dwarpal.Impersonation.apply(Scope.for_user(user), session)
    end)
    |> watch_impersonation(session)
  end

  # AD-03: the session is read at mount only, so an open page has to end the
  # view itself. A full load then gives the operator the scope they should have.
  defp watch_impersonation(socket, session) do
    with true <- connected?(socket) and Scope.impersonating?(socket.assigns.current_scope),
         # A live session may mount the scope in more than one hook.
         nil <- socket.assigns[:dwarpal_view_ends_at],
         %{"expires_at" => ends_at} <- session[Dwarpal.Impersonation.session_key()] do
      left = max(ends_at * 1000 - System.system_time(:millisecond), 0)
      Process.send_after(self(), {:dwarpal, :impersonation_expired}, left)
      operator = socket.assigns.current_scope.impersonator
      Events.subscribe_operator(operator.id)
      subscribe_settings()
      token = session["user_token"]
      session_id = token && Dwarpal.Auth.live_socket_id(token)

      socket
      |> assign(:dwarpal_view_ends_at, ends_at)
      |> attach_hook(
        :dwarpal_impersonation,
        :handle_info,
        &impersonation_message(&1, &2, session_id)
      )
      |> attach_hook(:dwarpal_impersonation, :handle_event, &impersonation_event/3)
    else
      _ -> socket
    end
  end

  defp impersonation_message({:dwarpal, :settings_changed}, socket, _session_id) do
    # The cache on this node may not have heard yet.
    Dwarpal.Settings.reload()

    if Dwarpal.Impersonation.enabled?(),
      do: {:halt, socket},
      else: {:halt, end_view(socket, :error, @view_turned_off)}
  end

  defp impersonation_message({:dwarpal, :impersonation_expired}, socket, _session_id),
    do: {:halt, end_view(socket, :error, @view_ran_out)}

  # Another session of the same operator may be viewing too, and goes on.
  defp impersonation_message({:dwarpal, :impersonation_stopped, event}, socket, session_id) do
    if event.session == session_id do
      Process.send_after(self(), {:dwarpal, :impersonation_over}, @cookie_settle_ms)
      {:halt, assign(socket, :dwarpal_view_stopped, true)}
    else
      {:halt, socket}
    end
  end

  defp impersonation_message({:dwarpal, :impersonation_over}, socket, _session_id),
    do: {:halt, end_view(socket, :info, @view_stopped)}

  defp impersonation_message({:dwarpal, :platform_roles_changed, _}, socket, _session_id) do
    operator = Accounts.get_user(socket.assigns.current_scope.impersonator.id)

    if Dwarpal.platform_can?(Scope.for_user(operator), Dwarpal.Impersonation.permission()),
      do: {:halt, socket},
      else: {:halt, end_view(socket, :error, @view_stopped)}
  end

  defp impersonation_message(_message, socket, _session_id), do: {:cont, socket}

  defp subscribe_settings do
    if server = Dwarpal.Config.get(:pubsub),
      do: Phoenix.PubSub.subscribe(server, Dwarpal.Settings.topic())
  end

  # Nothing runs once the view is stopped, or for an event queued ahead of the
  # timer's message.
  defp impersonation_event(_event, _params, socket) do
    cond do
      socket.assigns[:dwarpal_view_stopped] ->
        {:halt, socket}

      System.system_time(:second) < socket.assigns.dwarpal_view_ends_at ->
        {:cont, socket}

      true ->
        {:halt, end_view(socket, :error, @view_ran_out)}
    end
  end

  defp end_view(socket, kind, message) do
    socket
    |> put_flash(kind, message)
    |> redirect(to: Dwarpal.Config.get([:auth, :signed_in_path]))
  end
end
