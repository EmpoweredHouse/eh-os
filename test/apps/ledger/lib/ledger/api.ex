defmodule Ledger.Api do
  @moduledoc false

  use Plug.Builder

  plug EhosContract.Auth.Plug
  plug EhosContract.Plug, contracts: [Ledger.Contracts.Entries]
end
