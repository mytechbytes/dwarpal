defmodule Dwarpal.UserAgent do
  @moduledoc """
  A short, readable name for a browser's `User-Agent` header, such as
  `"Chrome on macOS"`, for the list of a user's sessions. It is a convenience
  for people, not a way to detect devices: the header can say anything.
  """

  @browsers [
    {"Edg/", "Edge"},
    {"OPR/", "Opera"},
    {"Firefox/", "Firefox"},
    {"Chrome/", "Chrome"},
    {"Safari/", "Safari"}
  ]

  @systems [
    {"Windows", "Windows"},
    {"Android", "Android"},
    {"iPhone", "iOS"},
    {"iPad", "iPadOS"},
    {"Mac OS X", "macOS"},
    {"Macintosh", "macOS"},
    {"CrOS", "ChromeOS"},
    {"Linux", "Linux"}
  ]

  @doc "A summary like `\"Firefox on Linux\"`, or `nil` when nothing is recognised."
  @spec summary(String.t() | nil) :: String.t() | nil
  def summary(nil), do: nil

  def summary(user_agent) when is_binary(user_agent) do
    browser = find(@browsers, user_agent)
    system = find(@systems, user_agent)

    case {browser, system} do
      {nil, nil} -> nil
      {browser, nil} -> browser
      {nil, system} -> system
      {browser, system} -> "#{browser} on #{system}"
    end
  end

  defp find(table, user_agent) do
    Enum.find_value(table, fn {needle, name} ->
      if String.contains?(user_agent, needle), do: name
    end)
  end
end
