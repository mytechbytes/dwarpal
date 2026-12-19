defmodule @@WEB_MODULE@@.AvatarController do
  use @@WEB_MODULE@@, :controller

  # Serves a picture someone uploaded as their profile photo. Each upload has a
  # new random name, so a browser may keep it for a year.
  def show(conn, %{"user_id" => user_id, "name" => name}) do
    case Dwarpal.Avatars.read(user_id, name) do
      {:ok, data, content_type} ->
        conn
        |> put_resp_content_type(content_type, nil)
        |> put_resp_header("cache-control", "public, max-age=31536000, immutable")
        |> put_resp_header("x-content-type-options", "nosniff")
        |> send_resp(200, data)

      {:error, :not_found} ->
        send_resp(conn, 404, "")
    end
  end
end
