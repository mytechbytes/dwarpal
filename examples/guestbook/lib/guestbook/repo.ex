defmodule Guestbook.Repo do
  use Ecto.Repo,
    otp_app: :guestbook,
    adapter: Ecto.Adapters.Postgres
end
