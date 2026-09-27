defmodule Ledger.Repo do
  @moduledoc false

  use Ecto.Repo, otp_app: :ledger, adapter: Ecto.Adapters.Postgres
end
