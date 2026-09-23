defmodule Ehos.Repo do
  use Ecto.Repo,
    otp_app: :ehos,
    adapter: Ecto.Adapters.Postgres
end
