defmodule Ehos.SignIn.CodeStoreContractTest do
  # attesto's own tests of what every code store must do, run against EHOS's. Each test's rows
  # stay in its sandbox, so the store needs nothing started and the module runs with the others.
  use Ehos.DataCase, async: true
  use Attesto.Test.CodeStoreContract, store: Ehos.SignIn.CodeStore, start: fn -> :ok end

  @moduletag evidence: "D-64"
end
