defmodule @@WEB_MODULE@@.UserLive.Settings do
  use @@WEB_MODULE@@, :live_view

  alias Dwarpal.Accounts
  alias Phoenix.LiveView.JS

  on_mount(
    {Dwarpal.Auth.LiveHooks, {:require_recent_auth, events: ~w(update_email), builtin: true}}
  )

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Account settings")}
        <:subtitle>{gettext("Manage your profile, email address and password")}</:subtitle>
      </.header>

      <.profile_tabs active={@live_action} />

      <.alert :if={!@confirmed?} kind="warning" id="unconfirmed_notice">
        {gettext("Your email address is not confirmed yet.")}
        <.link navigate={~p"/users/confirm"} class="underline">
          {gettext("Resend the confirmation email")}
        </.link>
      </.alert>

      <%= case @live_action do %>
        <% :overview -> %>
          {overview(assigns)}
        <% :security -> %>
          {security(assigns)}
        <% :data -> %>
          {data(assigns)}
      <% end %>

      <%!-- Each edit is a short form, so it opens in a drawer over the page. --%>
      <.drawer :if={@drawer == "photo"} id="photo_drawer" show on_cancel={JS.push("cancel")}>
        <:title>{gettext("Profile photo")}</:title>

        <div
          id="avatar_editor"
          phx-hook=".AvatarEditor"
          phx-update="ignore"
          data-not-image={gettext("That file is not a picture.")}
          data-failed={gettext("The picture could not be prepared.")}
          class="space-y-4"
        >
          <p class="text-sm text-ink-muted">
            {gettext(
              "Choose a picture, then drag it and zoom until your face sits inside the circle."
            )}
          </p>

          <div class="flex flex-col items-center gap-3">
            <div
              data-stage
              tabindex="0"
              role="group"
              aria-label={gettext("Crop area. Use the arrow keys to move the picture.")}
              class="relative size-[280px] touch-none select-none overflow-hidden rounded-card bg-surface-muted outline-offset-2 focus-visible:outline focus-visible:outline-2 focus-visible:outline-primary"
            >
              <canvas data-canvas width="280" height="280" class="size-full cursor-grab"></canvas>
              <div
                data-empty
                class="pointer-events-none absolute inset-0 flex items-center justify-center p-6 text-center text-sm text-ink-faint"
              >
                {gettext("No picture chosen yet")}
              </div>
              <div
                aria-hidden="true"
                class="pointer-events-none absolute inset-0 rounded-full shadow-[0_0_0_999px_rgb(0_0_0/0.5)] ring-2 ring-white/80"
              >
              </div>
            </div>

            <label class="flex w-[280px] items-center gap-3 text-sm text-ink-muted">
              <span>{gettext("Zoom")}</span>
              <input
                data-zoom
                type="range"
                min="1"
                max="4"
                step="0.01"
                value="1"
                disabled
                class="w-full accent-primary"
              />
            </label>

            <p data-error role="alert" class="hidden text-sm text-danger"></p>
          </div>

          <div class="flex flex-wrap items-center gap-2">
            <label class={button_class("secondary")}>
              {gettext("Choose picture")}
              <input
                data-file
                type="file"
                accept="image/png,image/jpeg,image/webp,image/gif"
                class="sr-only"
              />
            </label>
            <.button type="button" data-save variant="primary" disabled>
              {gettext("Use this crop")}
            </.button>
          </div>
        </div>

        <.form
          for={@avatar_form}
          id="avatar_url_form"
          phx-submit="use_avatar_url"
          class="mt-6 border-t border-line pt-4"
        >
          <.input
            field={@avatar_form[:avatar_url]}
            type="url"
            label={gettext("Or use a picture from a web address")}
            placeholder="https://"
          />
          <.button type="submit" variant="secondary">{gettext("Use this address")}</.button>
        </.form>

        <.button
          :if={@user.avatar_url}
          type="button"
          id="remove_avatar"
          variant="danger-outline"
          class="mt-4"
          phx-click="remove_avatar"
        >
          {gettext("Remove photo")}
        </.button>

        <script :type={Phoenix.LiveView.ColocatedHook} name=".AvatarEditor">
          // Crops a picture to a square in the browser and sends it as a small JPEG.
          const VIEW = 280;
          const OUT = 256;
          export default {
            mounted() {
              const el = this.el;
              this.stage = el.querySelector("[data-stage]");
              this.canvas = el.querySelector("[data-canvas]");
              this.ctx = this.canvas.getContext("2d");
              this.zoom = el.querySelector("[data-zoom]");
              this.save = el.querySelector("[data-save]");
              this.error = el.querySelector("[data-error]");
              this.empty = el.querySelector("[data-empty]");
              this.img = null;
              this.x = 0;
              this.y = 0;
              this.scale = 1;
              this.min = 1;

              el.querySelector("[data-file]").addEventListener("change", (e) => this.load(e.target.files[0]));
              this.zoom.addEventListener("input", () => this.setZoom(parseFloat(this.zoom.value)));
              this.save.addEventListener("click", () => this.send());

              let drag = null;
              this.canvas.addEventListener("pointerdown", (e) => {
                if (!this.img) return;
                drag = { x: e.clientX, y: e.clientY, ox: this.x, oy: this.y };
                this.canvas.setPointerCapture(e.pointerId);
                this.canvas.classList.replace("cursor-grab", "cursor-grabbing");
              });
              this.canvas.addEventListener("pointermove", (e) => {
                if (!drag) return;
                this.x = drag.ox + (e.clientX - drag.x);
                this.y = drag.oy + (e.clientY - drag.y);
                this.draw();
              });
              const end = () => {
                drag = null;
                this.canvas.classList.replace("cursor-grabbing", "cursor-grab");
              };
              this.canvas.addEventListener("pointerup", end);
              this.canvas.addEventListener("pointercancel", end);
              this.stage.addEventListener("keydown", (e) => {
                if (!this.img) return;
                const step = e.shiftKey ? 20 : 5;
                const move = { ArrowLeft: [-step, 0], ArrowRight: [step, 0], ArrowUp: [0, -step], ArrowDown: [0, step] }[e.key];
                if (move) {
                  e.preventDefault();
                  this.x += move[0];
                  this.y += move[1];
                  this.draw();
                } else if (e.key === "+" || e.key === "=") this.setZoom(this.scale / this.min + 0.1);
                else if (e.key === "-") this.setZoom(this.scale / this.min - 0.1);
              });
            },
            fail(message) {
              this.error.textContent = message;
              this.error.classList.remove("hidden");
            },
            load(file) {
              this.error.classList.add("hidden");
              if (!file) return;
              const bad = this.el.dataset.notImage;
              if (!file.type.startsWith("image/")) return this.fail(bad);
              const url = URL.createObjectURL(file);
              const img = new Image();
              img.onload = () => {
                URL.revokeObjectURL(url);
                this.img = img;
                // The shorter side fits the square, so the picture always covers it.
                this.min = VIEW / Math.min(img.width, img.height);
                this.scale = this.min;
                this.x = (VIEW - img.width * this.scale) / 2;
                this.y = (VIEW - img.height * this.scale) / 2;
                this.zoom.value = 1;
                this.zoom.disabled = false;
                this.save.disabled = false;
                this.empty.classList.add("hidden");
                this.draw();
              };
              img.onerror = () => {
                URL.revokeObjectURL(url);
                this.fail(bad);
              };
              img.src = url;
            },
            setZoom(factor) {
              if (!this.img) return;
              factor = Math.min(4, Math.max(1, factor));
              // Zoom around the centre of the square.
              const next = this.min * factor;
              const c = VIEW / 2;
              this.x = c - ((c - this.x) / this.scale) * next;
              this.y = c - ((c - this.y) / this.scale) * next;
              this.scale = next;
              this.zoom.value = factor;
              this.draw();
            },
            // The picture can be moved but never off the square, so no gap shows.
            clamp() {
              const w = this.img.width * this.scale;
              const h = this.img.height * this.scale;
              this.x = Math.min(0, Math.max(VIEW - w, this.x));
              this.y = Math.min(0, Math.max(VIEW - h, this.y));
            },
            paint(ctx, size) {
              const k = size / VIEW;
              ctx.fillStyle = "#fff";
              ctx.fillRect(0, 0, size, size);
              ctx.drawImage(this.img, this.x * k, this.y * k, this.img.width * this.scale * k, this.img.height * this.scale * k);
            },
            draw() {
              this.clamp();
              this.paint(this.ctx, VIEW);
            },
            send() {
              if (!this.img) return;
              const out = document.createElement("canvas");
              out.width = out.height = OUT;
              this.paint(out.getContext("2d"), OUT);
              this.save.disabled = true;
              out.toBlob((blob) => {
                if (!blob) {
                  this.save.disabled = false;
                  return this.fail(this.el.dataset.failed);
                }
                const reader = new FileReader();
                reader.onload = () => {
                  this.pushEvent("avatar_cropped", { data: reader.result }, () => (this.save.disabled = false));
                };
                reader.readAsDataURL(blob);
              }, "image/jpeg", 0.9);
            },
          };
        </script>
      </.drawer>

      <.drawer :if={@drawer == "profile"} id="profile_drawer" show on_cancel={JS.push("cancel")}>
        <:title>{gettext("Edit profile")}</:title>
        <.form
          for={@profile_form}
          id="profile_form"
          phx-change="validate_profile"
          phx-submit="update_profile"
        >
          <.input field={@profile_form[:name]} type="text" label={gettext("Name")} />
          <.input
            field={@profile_form[:locale]}
            type="select"
            label={gettext("Language")}
            options={@locales}
          />
          <.input
            name="user[use_workspace_time_zone]"
            id="profile_form_use_workspace_time_zone"
            type="checkbox"
            checked={@workspace_time_zone?}
            label={gettext("Use the workspace time zone")}
          />
          <.input
            :if={not @workspace_time_zone?}
            field={@profile_form[:time_zone]}
            type="text"
            label={gettext("Time zone")}
          />
          <.drawer_buttons label={gettext("Save profile")} />
        </.form>
      </.drawer>

      <.drawer :if={@drawer == "email"} id="email_drawer" show on_cancel={JS.push("cancel")}>
        <:title>{gettext("Change email")}</:title>
        <.form
          for={@email_form}
          id="email_form"
          phx-change="validate_email"
          phx-submit="update_email"
        >
          <.input
            field={@email_form[:email]}
            type="email"
            label={gettext("Email")}
            autocomplete="username"
            spellcheck="false"
            required
          />
          <.input
            :if={@has_password?}
            name="current_password"
            id="current_password_for_email"
            type="password"
            label={gettext("Current password")}
            value={@email_form_current_password}
            errors={@email_form_password_errors}
            autocomplete="current-password"
            required
          />
          <.drawer_buttons label={gettext("Change email")} />
        </.form>
      </.drawer>

      <.drawer :if={@drawer == "password"} id="password_drawer" show on_cancel={JS.push("cancel")}>
        <:title>{gettext("Change password")}</:title>
        <.form
          for={@password_form}
          id="password_form"
          action={~p"/users/settings/password"}
          method="post"
          phx-change="validate_password"
          phx-submit="update_password"
          phx-trigger-action={@trigger_submit}
        >
          <.input
            :if={@has_password?}
            name="current_password"
            id="current_password_for_password"
            type="password"
            label={gettext("Current password")}
            value={@current_password}
            autocomplete="current-password"
            required
          />
          <.input
            field={@password_form[:password]}
            type="password"
            label={gettext("New password")}
            autocomplete="new-password"
            hint={password_hint()}
            required
          />
          <.input
            field={@password_form[:password_confirmation]}
            type="password"
            label={gettext("Confirm new password")}
            autocomplete="new-password"
          />
          <input :if={!@has_password?} type="hidden" name="current_password" value="" />
          <.drawer_buttons label={gettext("Save password")} />
        </.form>
      </.drawer>
    </Layouts.app>
    """
  end

  ## Overview: who you are, where you belong, how you sign in

  defp overview(assigns) do
    ~H"""
    <div class="grid gap-6 lg:grid-cols-[22rem_minmax(0,1fr)]">
      <div class="space-y-5">
        <.card id="profile_card">
          <div class="flex items-center gap-4">
            <button
              type="button"
              id="change_photo"
              phx-click="edit"
              phx-value-section="photo"
              class="group relative rounded-full focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary"
            >
              <span class="sr-only">{gettext("Change profile photo")}</span>
              <.avatar name={@user.name} email={@user.email} src={@user.avatar_url} size="xl" />
              <span
                aria-hidden="true"
                class="absolute inset-0 flex items-center justify-center rounded-full bg-black/45 text-xs font-medium text-white opacity-0 transition group-hover:opacity-100 group-focus-visible:opacity-100"
              >
                {gettext("Change")}
              </span>
            </button>
            <div class="min-w-0">
              <p class="truncate text-lg font-semibold text-ink">{@user.name || @user.email}</p>
              <p class="truncate text-sm text-ink-faint">{@user.email}</p>
              <.badge variant={if @confirmed?, do: "success", else: "warning"} class="mt-1.5">
                {if @confirmed?, do: gettext("Confirmed"), else: gettext("Not confirmed")}
              </.badge>
            </div>
          </div>
        </.card>

        <.section_card id="about_section" title={gettext("About")} edit="profile">
          <dl>
            <.detail label={gettext("Name")}>{@user.name || "—"}</.detail>
            <.detail label={gettext("Language")}>{locale_label(@locales, @user.locale)}</.detail>
            <.detail label={gettext("Time zone")}>
              {@user.time_zone || gettext("Workspace time zone")}
            </.detail>
          </dl>
        </.section_card>

        <.section_card id="email_section" title={gettext("Email")} edit="email">
          <dl>
            <.detail label={gettext("Address")}>{@user.email}</.detail>
          </dl>
        </.section_card>
      </div>

      <div class="space-y-6">
        <section :if={@workspaces != []} id="your_workspaces">
          <h2 class="mb-3 text-lg font-semibold text-ink">{gettext("Your workspaces")}</h2>
          <div class="overflow-x-auto rounded-card border border-line bg-surface shadow-card">
            <table class="w-full text-sm">
              <thead>
                <tr class="text-left text-xs uppercase tracking-wide text-ink-faint">
                  <th class="px-4 py-3 font-medium">{gettext("Workspace")}</th>
                  <th class="px-4 py-3 font-medium">{gettext("Roles")}</th>
                  <th class="px-4 py-3 font-medium">{gettext("Joined")}</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={{workspace, membership} <- @workspaces} class="border-t border-line">
                  <td class="px-4 py-3 font-medium text-ink">{workspace.name}</td>
                  <td class="px-4 py-3">
                    <span class="flex flex-wrap gap-1">
                      <.badge :for={role <- membership.roles}>{role}</.badge>
                    </span>
                  </td>
                  <td class="px-4 py-3 text-ink-muted">
                    {Calendar.strftime(membership.inserted_at, "%b %d, %Y")}
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>

        <section :for={org <- @organisation} id={"your_place_#{org.workspace.id}"}>
          <h2 class="mb-3 text-lg font-semibold text-ink">
            {gettext("Your place in %{workspace}", workspace: org.workspace.name)}
          </h2>
          <.card>
            <dl>
              <.detail label={gettext("Departments")}>
                <span :if={org.departments == []} class="text-ink-muted">—</span>
                <ul :if={org.departments != []} class="space-y-1">
                  <li :for={d <- org.departments} class="flex flex-wrap items-center gap-2">
                    <span class="font-medium">{d.department.name}</span>
                    <span class="text-ink-muted">{d.role.name}</span>
                    <.badge :if={d.is_primary} variant="primary">{gettext("Primary")}</.badge>
                  </li>
                </ul>
              </.detail>
              <.detail label={gettext("Reports to")}>
                <span :if={org.manager}>{Dwarpal.Departments.Profile.name(org.manager)}</span>
                <span :if={is_nil(org.manager)} class="text-ink-muted">{gettext("No manager")}</span>
              </.detail>
            </dl>

            <div :if={length(org.outline) > 1} class="mt-4 border-t border-line pt-4">
              <h3 class="mb-2 text-sm font-semibold text-ink">{gettext("Your reporting line")}</h3>
              <p class="mb-3 text-xs text-ink-faint">
                {gettext("Everyone above you, up to the top, and everyone below you.")}
              </p>
              <ul id={"reporting_line_#{org.workspace.id}"} class="space-y-1">
                <li
                  :for={row <- org.outline}
                  class={[
                    "flex flex-wrap items-baseline gap-x-2 rounded-field px-2 py-1 text-sm",
                    row.kind == :you && "bg-surface-muted font-semibold text-ink"
                  ]}
                  style={"margin-left: #{row.depth * 1.25}rem"}
                  aria-current={row.kind == :you && "true"}
                >
                  <span class={row.kind != :you && "text-ink"}>
                    {Dwarpal.Departments.Profile.name(row.person)}
                  </span>
                  <.badge :if={row.kind == :you}>{gettext("You")}</.badge>
                  <span :if={row.department} class="text-xs text-ink-faint">
                    {row.department.name}
                  </span>
                </li>
              </ul>
              <p :if={org.more > 0} class="mt-2 text-xs text-ink-faint">
                {ngettext("and %{count} more below", "and %{count} more below", org.more,
                  count: org.more
                )}
              </p>
            </div>
          </.card>
        </section>

        <section id="security_summary">
          <div class="mb-3 flex items-center justify-between">
            <h2 class="text-lg font-semibold text-ink">{gettext("Sign-in & security")}</h2>
            <.link
              navigate={~p"/users/settings/security"}
              class="text-sm font-medium text-primary hover:underline"
            >
              {gettext("Manage")}
            </.link>
          </div>
          <ul class="divide-y divide-line rounded-card border border-line bg-surface shadow-card">
            <.summary_row title={gettext("Password")} on={@has_password?} />
            <.summary_row
              :if={Dwarpal.Settings.enabled?("two_factor.enabled")}
              title={gettext("Two-factor authentication")}
              on={@two_factor?}
            />
            <.summary_row
              :if={Dwarpal.Passkeys.enabled?()}
              title={gettext("Passkeys")}
              on={@passkeys?}
            />
            <li :if={@providers != []} class="flex items-center justify-between px-4 py-3 text-sm">
              <span class="font-medium text-ink">{gettext("Linked accounts")}</span>
              <.badge variant="info">
                {ngettext("%{count} linked", "%{count} linked", length(@identities))}
              </.badge>
            </li>
          </ul>
        </section>
      </div>
    </div>
    """
  end

  ## Security: password, second factor, passkeys and linked accounts

  defp security(assigns) do
    ~H"""
    <div class="max-w-3xl space-y-5">
      <.section_card id="password_section" title={gettext("Password")}>
        <:actions>
          <button
            type="button"
            id="edit_password"
            phx-click="edit"
            phx-value-section="password"
            class={button_class("outline", "sm")}
          >
            {gettext("Change password")}
          </button>
        </:actions>
        <p class="text-sm text-ink-muted">
          {if @has_password?,
            do: gettext("You sign in with a password."),
            else: gettext("You have no password yet. Set one to sign in with it.")}
        </p>
      </.section_card>

      <.section_card
        :if={Dwarpal.Settings.enabled?("two_factor.enabled")}
        id="two_factor_section"
        title={gettext("Two-factor authentication")}
      >
        <:actions>
          <.link
            navigate={~p"/users/settings/two-factor"}
            id="two_factor_link"
            class={button_class("outline", "sm")}
          >
            {gettext("Manage")}
          </.link>
        </:actions>
        <p class="text-sm text-ink-muted">
          {if @two_factor?,
            do: gettext("A second step is on for every sign-in."),
            else: gettext("Add a second step to every sign-in.")}
        </p>
      </.section_card>

      <.section_card
        :if={Dwarpal.Passkeys.enabled?()}
        id="passkeys_section"
        title={gettext("Passkeys")}
      >
        <:actions>
          <.link
            navigate={~p"/users/settings/passkeys"}
            id="passkeys_link"
            class={button_class("outline", "sm")}
          >
            {gettext("Manage")}
          </.link>
        </:actions>
        <p class="text-sm text-ink-muted">
          {if @passkeys?,
            do: gettext("You can sign in with a passkey on this device."),
            else: gettext("Sign in with your fingerprint, face or device PIN.")}
        </p>
      </.section_card>

      <.section_card id="sessions_section" title={gettext("Sessions")}>
        <p class="mb-3 text-sm text-ink-muted">
          {gettext("Sign out of this device, or everywhere you are signed in.")}
        </p>
        <div class="flex flex-wrap gap-2">
          <.link
            href={~p"/users/log-out"}
            method="delete"
            id="log_out_everywhere"
            class={button_class("outline", "sm")}
          >
            {gettext("Log out of this device")}
          </.link>
          <.link
            href={~p"/users/log-out?all=true"}
            method="delete"
            id="log_out_all"
            class={button_class("outline", "sm")}
          >
            {gettext("Log out of all devices")}
          </.link>
        </div>
      </.section_card>

      <.section_card :if={@providers != []} id="sign_in_methods" title={gettext("Sign-in methods")}>
        <ul class="divide-y divide-line">
          <li
            :for={provider <- @providers}
            id={"provider_#{provider}"}
            class="flex items-center justify-between py-2.5"
          >
            <span class="text-sm font-medium text-ink">{provider_name(provider)}</span>
            <%= if linked?(@identities, provider) do %>
              <button
                id={"unlink_#{provider}"}
                phx-click="unlink"
                phx-value-provider={provider}
                disabled={!can_unlink?(@user, provider)}
                class={button_class(nil, "sm")}
              >
                {gettext("Unlink")}
              </button>
            <% else %>
              <.link
                id={"link_#{provider}"}
                href={~p"/auth/#{provider}?intent=link"}
                class={button_class(nil, "sm")}
              >
                {gettext("Link")}
              </.link>
            <% end %>
          </li>
        </ul>
      </.section_card>
    </div>
    """
  end

  ## Data and privacy

  defp data(assigns) do
    ~H"""
    <div class="max-w-3xl space-y-5">
      <.section_card
        :if={Dwarpal.Settings.enabled?("account.export_enabled")}
        id="export_section"
        title={gettext("Your data")}
      >
        <p class="mb-3 text-sm text-ink-muted">
          {gettext("Download a copy of everything we hold about you.")}
        </p>
        <.link
          href={~p"/users/settings/export"}
          id="export_data"
          class={button_class("outline", "sm")}
        >
          {gettext("Download a copy of your data")}
        </.link>
      </.section_card>

      <section
        :if={Dwarpal.Settings.enabled?("account.deletion_enabled")}
        id="account_data"
        class="rounded-card border border-error/40 bg-surface p-5"
      >
        <h2 class="text-base font-semibold text-ink">{gettext("Delete account")}</h2>
        <%= if @deletion_scheduled_at do %>
          <p class="my-3 text-sm text-danger" id="deletion_scheduled">
            {gettext("Your account is scheduled for deletion on %{date}.",
              date: Calendar.strftime(@deletion_scheduled_at, "%Y-%m-%d")
            )}
          </p>
          <.link
            href={~p"/users/settings/delete/cancel"}
            method="post"
            id="cancel_deletion"
            class={button_class("secondary", "sm")}
          >
            {gettext("Cancel deletion")}
          </.link>
        <% else %>
          <p class="my-3 text-sm text-ink-muted">
            {gettext("Sign back in during the grace window to cancel.")}
          </p>
          <.link
            href={~p"/users/settings/delete"}
            method="post"
            id="delete_account"
            class={button_class("danger-outline", "sm")}
            data-confirm={
              gettext("Delete your account? Sign back in during the grace window to cancel.")
            }
          >
            {gettext("Delete account")}
          </.link>
        <% end %>
      </section>
    </div>
    """
  end

  attr(:title, :string, required: true)
  attr(:on, :boolean, required: true)

  defp summary_row(assigns) do
    ~H"""
    <li class="flex items-center justify-between px-4 py-3 text-sm">
      <span class="font-medium text-ink">{@title}</span>
      <.badge variant={if @on, do: "success", else: "neutral"}>
        {if @on, do: gettext("On"), else: gettext("Off")}
      </.badge>
    </li>
    """
  end

  attr(:label, :string, required: true)

  defp drawer_buttons(assigns) do
    ~H"""
    <div class="flex gap-2 pt-2">
      <.button phx-disable-with={gettext("Saving...")} variant="primary">{@label}</.button>
      <button type="button" phx-click="cancel" class={button_class("outline")}>
        {gettext("Cancel")}
      </button>
    </div>
    """
  end

  defp locale_label(locales, locale),
    do: Enum.find_value(locales, locale || "—", fn {name, value} -> value == locale && name end)

  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user

    {
      :ok,
      socket
      |> assign(
        user: user,
        confirmed?: Accounts.confirmed?(user),
        has_password?: user.hashed_password != nil,
        drawer: nil,
        two_factor?: Dwarpal.TwoFactor.enabled_for?(user),
        passkeys?: Dwarpal.Passkeys.any?(user),
        workspaces: list_workspaces(user),
        locales: locale_options(),
        current_password: nil,
        email_form_current_password: nil,
        email_form_password_errors: [],
        trigger_submit: false,
        providers: Dwarpal.OAuth.enabled_providers(),
        identities: Dwarpal.Identities.list_identities(user),
        deletion_scheduled_at: user.deletion_scheduled_at
      )
      |> assign(workspace_time_zone?: is_nil(user.time_zone))
      |> assign_profile_form(Accounts.change_user_profile(user))
      |> assign_avatar_form(user)
      |> assign_email_form(Accounts.change_user_email(user))
      |> assign_password_form(Accounts.change_user_password(user))
      |> assign_organisation()
    }
  end

  ## Drawers

  def handle_event("edit", %{"section" => section}, socket)
      when section in ~w(profile email password photo),
      do: {:noreply, assign(socket, drawer: section)}

  def handle_event("cancel", _params, socket), do: {:noreply, assign(socket, drawer: nil)}

  ## Profile photo

  def handle_event("avatar_cropped", %{"data" => "data:image/jpeg;base64," <> encoded}, socket) do
    with {:ok, bytes} <- Base.decode64(encoded),
         {:ok, user} <- Dwarpal.Avatars.put(socket.assigns.user, bytes) do
      {:reply, %{}, photo_saved(socket, user, gettext("Profile photo updated."))}
    else
      {:error, reason} ->
        {:reply, %{}, put_flash(socket, :error, avatar_error(reason))}

      :error ->
        {:reply, %{}, put_flash(socket, :error, avatar_error(:type_not_allowed))}
    end
  end

  def handle_event("avatar_cropped", _params, socket),
    do: {:reply, %{}, put_flash(socket, :error, avatar_error(:type_not_allowed))}

  def handle_event("use_avatar_url", %{"user" => %{"avatar_url" => url}}, socket) do
    user = socket.assigns.user

    case Accounts.update_user_profile(user, %{
           "name" => user.name,
           "locale" => user.locale,
           "time_zone" => user.time_zone,
           "avatar_url" => String.trim(url)
         }) do
      {:ok, updated} ->
        {:noreply, photo_saved(socket, updated, gettext("Profile photo updated."))}

      {:error, changeset} ->
        errors = for {:avatar_url, error} <- changeset.errors, do: {:avatar_url, error}
        {:noreply, assign(socket, avatar_form: avatar_form(String.trim(url), errors))}
    end
  end

  def handle_event("remove_avatar", _params, socket) do
    case Dwarpal.Avatars.remove(socket.assigns.user) do
      {:ok, user} -> {:noreply, photo_saved(socket, user, gettext("Profile photo removed."))}
      {:error, _} -> {:noreply, put_flash(socket, :error, avatar_error(:storage))}
    end
  end

  ## Sign-in methods

  def handle_event("unlink", %{"provider" => provider}, socket) do
    user = socket.assigns.user

    with {:ok, provider} <- Dwarpal.OAuth.parse_provider(provider),
         :ok <- Dwarpal.Identities.unlink_identity(user, provider) do
      {:noreply,
       socket
       |> put_flash(
         :info,
         gettext("%{provider} account unlinked.", provider: provider_name(provider))
       )
       |> assign(identities: Dwarpal.Identities.list_identities(user))}
    else
      {:error, :last_sign_in_method} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("That is your only way to sign in, so it cannot be removed.")
         )}

      _ ->
        {:noreply, put_flash(socket, :error, gettext("That account is not linked."))}
    end
  end

  ## Profile

  def handle_event("validate_profile", %{"user" => params}, socket) do
    {follow?, params} = time_zone_choice(params)
    changeset = Accounts.change_user_profile(socket.assigns.user, params)

    {:noreply,
     socket
     |> assign(workspace_time_zone?: follow?)
     |> assign_profile_form(Map.put(changeset, :action, :validate))}
  end

  def handle_event("update_profile", %{"user" => params}, socket) do
    {_follow?, params} = time_zone_choice(params)

    case Accounts.update_user_profile(socket.assigns.user, params) do
      {:ok, user} ->
        # Switch the page to the chosen language before the message is built.
        Dwarpal.Locale.set(user.locale)

        {:noreply,
         socket
         |> assign(user: user, locale: user.locale, drawer: nil)
         |> assign(workspace_time_zone?: is_nil(user.time_zone))
         |> put_flash(:info, gettext("Profile updated."))
         |> assign_profile_form(Accounts.change_user_profile(user))}

      {:error, changeset} ->
        {:noreply, assign_profile_form(socket, changeset)}
    end
  end

  ## Email

  def handle_event("validate_email", params, socket) do
    %{"user" => user_params} = params
    changeset = Accounts.change_user_email(socket.assigns.user, user_params)

    {:noreply,
     socket
     |> assign(email_form_current_password: params["current_password"])
     |> assign_email_form(Map.put(changeset, :action, :validate))}
  end

  def handle_event("update_email", params, socket) do
    %{"user" => user_params} = params
    user = socket.assigns.user

    case Accounts.request_user_email_change(
           user,
           params["current_password"],
           user_params,
           &url(~p"/users/settings/confirm-email/#{&1}")
         ) do
      {:ok, _new_email} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           gettext("A link to confirm your email change has been sent to the new address.")
         )
         |> assign(email_form_current_password: nil, email_form_password_errors: [], drawer: nil)
         |> assign_email_form(Accounts.change_user_email(user))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(email_form_password_errors: field_errors(changeset, :current_password))
         |> assign_email_form(changeset)}
    end
  end

  ## Password

  def handle_event("validate_password", params, socket) do
    %{"user" => user_params} = params
    changeset = Accounts.change_user_password(socket.assigns.user, user_params)

    {:noreply,
     socket
     |> assign(current_password: params["current_password"])
     |> assign_password_form(Map.put(changeset, :action, :validate))}
  end

  def handle_event("update_password", params, socket) do
    %{"user" => user_params} = params
    changeset = Accounts.change_user_password(socket.assigns.user, user_params)

    if changeset.valid? do
      # The form posts to a controller, because changing the password signs
      # the user in again with a fresh session.
      {:noreply, assign(socket, trigger_submit: true)}
    else
      {:noreply, assign_password_form(socket, Map.put(changeset, :action, :insert))}
    end
  end

  defp list_workspaces(user) do
    if Dwarpal.Tenancy.workspace_screens?(Dwarpal.Tenancy.configured()),
      do: Dwarpal.Workspaces.list_workspaces(user),
      else: []
  end

  # Where the person sits in each workspace: departments, manager and the
  # reporting line around them. Only workspaces where there is something to show.
  defp assign_organisation(socket) do
    user = socket.assigns.user

    organisation =
      for {workspace, _membership} <- socket.assigns.workspaces,
          Dwarpal.Departments.enabled?(),
          {:ok, scope} <- [Dwarpal.Workspaces.load_scope(user, workspace.slug)],
          profile = Dwarpal.Departments.Profile.for_user(scope, user.id),
          profile != nil,
          do: Map.put(profile, :workspace, workspace)

    assign(socket, organisation: organisation)
  end

  defp photo_saved(socket, user, message) do
    socket
    |> put_flash(:info, message)
    |> assign(user: user, drawer: nil)
    |> assign_profile_form(Accounts.change_user_profile(user))
    |> assign_avatar_form(user)
  end

  # The address field never shows the path of an uploaded picture.
  defp assign_avatar_form(socket, user) do
    url = if Dwarpal.Avatars.uploaded?(user.avatar_url), do: "", else: user.avatar_url
    assign(socket, avatar_form: avatar_form(url, []))
  end

  defp avatar_form(url, errors),
    do: to_form(%{"avatar_url" => url}, as: "user", id: "avatar_url_form", errors: errors)

  defp avatar_error(:too_large), do: gettext("That picture is too large.")
  defp avatar_error(:type_not_allowed), do: gettext("Use a PNG, JPEG or WebP picture.")
  defp avatar_error(:empty), do: gettext("That picture is empty.")
  defp avatar_error(_), do: gettext("The picture could not be saved. Try again.")

  # A ticked box means "no zone of my own".
  defp time_zone_choice(params) do
    case Map.pop(params, "use_workspace_time_zone") do
      {"true", params} -> {true, Map.put(params, "time_zone", nil)}
      {_, params} -> {false, params}
    end
  end

  defp assign_profile_form(socket, changeset),
    do: assign(socket, profile_form: to_form(changeset, as: "user", id: "profile_form"))

  defp assign_email_form(socket, changeset),
    do: assign(socket, email_form: to_form(changeset, as: "user", id: "email_form"))

  defp assign_password_form(socket, changeset),
    do: assign(socket, password_form: to_form(changeset, as: "user", id: "password_form"))

  defp field_errors(changeset, field) do
    for {^field, {message, _opts}} <- changeset.errors, do: message
  end

  # How each language is named in its own language.
  @locale_names %{"en" => "English", "hi" => "हिन्दी"}

  defp locale_options do
    for locale <- Dwarpal.Config.get([:profile, :locales]) do
      {Map.get(@locale_names, Dwarpal.Locale.language(locale), locale), locale}
    end
  end

  defp provider_name(:google), do: "Google"
  defp provider_name(:microsoft), do: "Microsoft"

  defp linked?(identities, provider),
    do: Enum.any?(identities, &(&1.provider == Atom.to_string(provider)))

  defp can_unlink?(user, provider), do: Dwarpal.Identities.can_unlink?(user, provider)
end
