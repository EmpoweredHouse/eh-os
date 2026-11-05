defmodule Ehos.Repo do
  use Boundary

  use Ecto.Repo,
    otp_app: :ehos,
    adapter: Ecto.Adapters.Postgres
end
