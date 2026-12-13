defmodule @@WEB_MODULE@@.AuthComponents do
  @moduledoc "Buttons for signing in with a provider."
  use Phoenix.Component
  use @@WEB_MODULE@@, :verified_routes

  @labels %{google: "Google", microsoft: "Microsoft"}

  attr(:providers, :list, required: true)

  def provider_buttons(assigns) do
    assigns = assign(assigns, :labels, @labels)

    ~H"""
    <div :if={@providers != []} id="provider_buttons" class="space-y-2">
      <div class="divider">or</div>
      <.link
        :for={provider <- @providers}
        href={~p"/auth/#{provider}"}
        id={"sign_in_with_#{provider}"}
        class="btn btn-outline w-full"
      >
        Continue with {Map.fetch!(@labels, provider)}
      </.link>
    </div>
    """
  end
end
