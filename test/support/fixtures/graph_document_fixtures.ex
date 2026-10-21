defmodule Ehos.GraphDocumentFixtures do
  @moduledoc """
  Domain graph documents a deployment of `ledger` may bring (D-123): eh-os-contract's own fixture
  for the domain, as it is, of another version of the format, or changed by a test.
  """

  @fixtures Path.join(Mix.Project.deps_paths()[:eh_os_contract_graph], "test/fixtures")

  @doc "The bytes of eh-os-contract's fixture document of the domain `name`."
  def graph_fixture(name \\ "ledger"),
    do: @fixtures |> Path.join("domain.#{name}.json") |> File.read!()

  @doc "`ledger`'s document as eh-os-contract wrote it, byte for byte."
  def ledger_graph, do: graph_fixture()

  @doc "`ledger`'s document, decoded, changed by `change`, and encoded again."
  def ledger_graph(change),
    do: graph_fixture() |> Jason.decode!() |> change.() |> Jason.encode!()

  @doc "`ledger`'s document as one of version `n` of the format, which EHOS skips unless `n` is 1."
  def ledger_graph_of_version(n),
    do: ledger_graph(&Map.put(&1, "schema", "eh_os_contract.graph.v#{n}"))
end
