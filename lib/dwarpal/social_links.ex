defmodule Dwarpal.SocialLinks do
  @moduledoc """
  The social media links shown in the footer of the screens and of emails.

  The site's links default to `config :dwarpal, social: [...]`, and a platform
  administrator changes them on the General screen. A workspace can set its own
  on its settings screen. Nothing is shown until a link is added.

  The settings are `social.x`, `social.linkedin`, `social.facebook`,
  `social.instagram`, `social.youtube` and `social.github`.
  """

  alias Dwarpal.Settings
  alias Dwarpal.Workspaces.Workspace

  @networks [
    x: "X",
    linkedin: "LinkedIn",
    facebook: "Facebook",
    instagram: "Instagram",
    youtube: "YouTube",
    github: "GitHub"
  ]

  @type link :: %{network: atom(), label: String.t(), url: String.t()}

  @doc "Every network a link can be set for, with its name, in display order."
  @spec networks() :: [{atom(), String.t()}]
  def networks, do: @networks

  @doc """
  The links to show. A workspace that has added any link shows only its own;
  one that has added none, and `nil`, show the site's.
  """
  @spec get(Workspace.t() | nil) :: [link()]
  def get(workspace \\ nil)
  def get(nil), do: links(&Settings.get/1)

  def get(%Workspace{} = workspace) do
    own = own(workspace)

    case links(&own[&1]) do
      [] -> get(nil)
      links -> links
    end
  end

  @doc "What `workspace` itself has set, as `%{\"social.x\" => url}`."
  @spec own(Workspace.t()) :: %{String.t() => String.t()}
  def own(%Workspace{id: id}),
    do: Settings.workspace_overrides(id, Enum.map(@networks, &key(elem(&1, 0))))

  @doc "The setting that holds the link for `network`."
  @spec key(atom()) :: String.t()
  def key(network), do: "social.#{network}"

  defp links(value) do
    for {network, label} <- @networks, url = value.(key(network)), url != "" do
      %{network: network, label: label, url: url}
    end
  end
end
