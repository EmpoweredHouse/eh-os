defmodule Ehos.Repo do
  @moduledoc """
  EHOS's Ecto repository, on PostgreSQL. A context queries the tables it owns through it.
  """

  use Boundary, exports: [Migrations, Prune]

  use Ecto.Repo,
    otp_app: :ehos,
    adapter: Ecto.Adapters.Postgres
end
