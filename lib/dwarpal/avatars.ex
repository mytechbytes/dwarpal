defmodule Dwarpal.Avatars do
  @moduledoc """
  Profile pictures a person uploads. The bytes go to the configured
  `Dwarpal.Storage` adapter under `users/<user id>/avatars/`, and the user's
  `avatar_url` becomes a path on your own app (`/avatars/<user id>/<name>`), so
  it works wherever an `avatar_url` already does. A URL to a picture hosted
  elsewhere stays a plain `avatar_url`.

      {:ok, user} = Dwarpal.Avatars.put(user, jpeg_bytes)
      {:ok, bytes, "image/jpeg"} = Dwarpal.Avatars.read(user.id, "<name>.jpg")
      {:ok, user} = Dwarpal.Avatars.remove(user)

  The browser crops the picture to a square before sending it. The server does
  not trust that: it checks the size and the file's own bytes (PNG, JPEG or
  WebP), and every upload gets a new random name, so an old picture is never
  served from a cache after it is replaced.

  Errors from `put/2`: `:empty`, `:too_large`, `:type_not_allowed`,
  `{:storage, reason}`.
  """
  alias Dwarpal.Accounts.User
  alias Dwarpal.Files.ContentType

  @max_bytes 1_048_576
  @types %{"image/jpeg" => "jpg", "image/png" => "png", "image/webp" => "webp"}
  @name ~r/\A[0-9a-f]{32}\.(jpg|png|webp)\z/

  defp repo, do: Dwarpal.Config.get(:repo)
  defp adapter, do: Dwarpal.Storage.adapter()

  @doc "The largest picture accepted, in bytes."
  def max_bytes, do: @max_bytes

  @doc "Stores `data` as the user's picture and points `avatar_url` at it."
  @spec put(User.t(), binary()) :: {:ok, User.t()} | {:error, term()}
  def put(%User{} = user, data) when is_binary(data) do
    with :ok <- check(data),
         ext = Map.fetch!(@types, ContentType.sniff(data)),
         name = Base.encode16(:crypto.strong_rand_bytes(16), case: :lower) <> "." <> ext,
         :ok <- store(user, name, data),
         {:ok, updated} <- set_url(user, "/avatars/#{user.id}/#{name}") do
      cleanup(user.avatar_url)
      {:ok, updated}
    end
  end

  @doc "Clears the picture, whether uploaded or a URL, and deletes an uploaded file."
  @spec remove(User.t()) :: {:ok, User.t()} | {:error, Ecto.Changeset.t()}
  def remove(%User{} = user) do
    with {:ok, updated} <- set_url(user, nil) do
      cleanup(user.avatar_url)
      {:ok, updated}
    end
  end

  @doc "Reads an uploaded picture and its content type."
  @spec read(String.t(), String.t()) :: {:ok, binary(), String.t()} | {:error, :not_found}
  def read(user_id, name) when is_binary(user_id) and is_binary(name) do
    with {:ok, _} <- Ecto.UUID.cast(user_id),
         true <- Regex.match?(@name, name),
         {:ok, data} <- adapter().read(key(user_id, name)) do
      {:ok, data, ContentType.sniff(data) || "application/octet-stream"}
    else
      _ -> {:error, :not_found}
    end
  end

  @doc "Whether `url` is a picture this module stored."
  def uploaded?(url), do: match?({_, _}, parse(url))

  @doc """
  Profile form params made safe to save: an uploaded picture stays when the form's
  URL field is left empty (the field never shows the upload's own path).
  """
  def keep_upload(%User{avatar_url: url}, %{"avatar_url" => ""} = params) do
    if uploaded?(url), do: Map.delete(params, "avatar_url"), else: params
  end

  def keep_upload(_user, params), do: params

  @doc "Deletes the stored file behind `url`, when `url` is an uploaded picture."
  def cleanup(url) do
    case parse(url) do
      {id, name} -> adapter().delete(key(id, name))
      nil -> :ok
    end

    :ok
  end

  defp parse("/avatars/" <> rest) do
    with [id, name] <- String.split(rest, "/"),
         {:ok, id} <- Ecto.UUID.cast(id),
         true <- Regex.match?(@name, name) do
      {id, name}
    else
      _ -> nil
    end
  end

  defp parse(_), do: nil

  defp check(<<>>), do: {:error, :empty}
  defp check(data) when byte_size(data) > @max_bytes, do: {:error, :too_large}

  defp check(data),
    do:
      if(Map.has_key?(@types, ContentType.sniff(data)),
        do: :ok,
        else: {:error, :type_not_allowed}
      )

  defp store(user, name, data) do
    case adapter().put(key(user.id, name), data, ContentType.sniff(data)) do
      :ok -> :ok
      {:error, reason} -> {:error, {:storage, reason}}
    end
  end

  defp key(user_id, name), do: "users/#{user_id}/avatars/#{name}"

  defp set_url(user, url),
    do: user |> Ecto.Changeset.change(avatar_url: url) |> repo().update()
end
