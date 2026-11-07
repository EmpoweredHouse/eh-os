defmodule Ehos.Repo do
  use Boundary, exports: [Prune]

  use Ecto.Repo,
    otp_app: :ehos,
    adapter: Ecto.Adapters.Postgres
end
