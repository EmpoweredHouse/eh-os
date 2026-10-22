defmodule Ehos.GraphDocumentFixtures do
  @moduledoc """
  Domain graph documents a deployment of `ledger` may bring (D-123): eh-os-contract's own fixture
  for the domain, as it is, of another version of the format, or changed by a test; and, since
  D-134, its contracts' documents and eh-os-contract's fixtures of other domains' parts.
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

  @doc """
  A domain graph document of the application `application` that publishes `publishes` and
  subscribes to `subscribes`, built from `ledger`'s by its one contract (D-132).
  """
  def domain_graph(application, publishes, subscribes) do
    publication = &%{"id" => "publication:" <> &1, "name" => &1, "label" => nil, "source" => nil}

    graph_fixture()
    |> Jason.decode!()
    |> Map.put("name", application)
    |> put_in(["nodes", "publication"], Enum.map(Enum.uniq(publishes ++ subscribes), publication))
    |> put_in(
      ["relations", "publishes"],
      for name <- publishes do
        %{
          "id" => "publishes:" <> name,
          "from" => "contract:ledger.bookkeeping",
          "to" => "publication:" <> name,
          "event" => "event:ledger.bookkeeping:month_booked"
        }
      end
    )
    |> put_in(
      ["relations", "subscribed_by"],
      for name <- subscribes do
        %{
          "id" => "subscribed_by:" <> name,
          "from" => "publication:" <> name,
          "to" => "contract:ledger.bookkeeping",
          "as" => "received"
        }
      end
    )
    |> Jason.encode!()
  end

  @doc "The bytes of eh-os-contract's fixture document `file`, a contract's or a process module's."
  def part_fixture(file), do: @fixtures |> Path.join("#{file}.json") |> File.read!()

  @doc """
  A contract's document of `ledger`'s domain, `contract` among those its domain's document names:
  eh-os-contract's `lending.circulation`, moved into `Ledger.Domain` under that id, and changed by
  `change` (D-134).
  """
  def ledger_contract_graph(contract \\ "ledger.bookkeeping", change \\ & &1) do
    part_fixture("lending.circulation")
    |> Jason.decode!()
    |> Map.merge(%{"domain" => "Ledger.Domain", "contract" => contract})
    |> change.()
    |> Jason.encode!()
  end
end
