defmodule Ledger.Api do
  @moduledoc false

  use Plug.Builder

  plug EhOsContract.Auth.Plug
  plug EhOsContract.Plug, contracts: [Ledger.Contracts.Entries]
end
