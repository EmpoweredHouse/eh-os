defmodule Ehos.Landscape.KeepingTest do
  # D-123's Confirmation, for what a deployment keeps of the graph documents it brings (#774): each
  # once per application and digest, the versions it skipped once each, and a set that is refused
  # refusing the deployment, recorded, with nothing kept. How one document is read is
  # `Ehos.Landscape.DocumentTest`'s; a promotion's copy and a teardown are in `Ehos.PromotionsTest`,
  # a rotation's copy in `Ehos.DeploymentSecretsTest`.
  use Ehos.DataCase, async: true, group: :ledger_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GraphDocumentFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.{ClusterMock, Deployment}
  alias Ehos.Landscape
  alias Ehos.Landscape.{Document, GraphDocument}

  @moduletag evidence: "D-123"

  @v1 "test/support/fixtures/manifests/ledger.json"
  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    {:ok, version, :created} = Applications.submit_manifest(admin, File.read!(@v1))
    {:ok, _} = put_in_force(admin, version, target)

    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)

    %{admin: admin, target: target}
  end

  defp deploy(c, documents),
    do: Deployments.deploy(c.admin, c.target, @image, File.read!(@v2), documents: documents)

  defp refused,
    do:
      Repo.all(from e in Event, where: e.action == "deployment.deploy" and e.outcome == :refused)

  defp nothing_kept? do
    not Repo.exists?(Deployment) and not Repo.exists?(GraphDocument) and
      not Repo.exists?(from c in "deployment_graph_documents", select: 1)
  end

  describe "a deployment that brings graph documents" do
    test "keeps each once for its application, by EHOS's digest, however often deployed", c do
      {:ok, kept} = Document.read("ledger", ledger_graph())

      assert {:ok, first} = deploy(c, [ledger_graph()])
      assert {:ok, second} = deploy(c, [ledger_graph()])

      assert [%GraphDocument{} = document] = Repo.all(GraphDocument)
      assert document.digest == kept.digest
      assert document.domain == "ledger"
      assert document.document == kept.document
      assert document.application_id == first.application_id

      assert Landscape.documents(first) == [document]
      assert Landscape.documents(second) == [document]
      assert Repo.reload!(first).graph_skipped_versions == []
    end

    test "gives each document's JSON text, the domain's first, and none of a deployment without",
         c do
      {:ok, deployment} = deploy(c, [ledger_contract_graph(), ledger_graph()])
      {:ok, without} = Deployments.deploy(c.admin, c.target, @image, File.read!(@v2))

      assert [domain, contract] =
               deployment.id |> Landscape.documents_json() |> Enum.map(&Jason.decode!/1)

      assert [domain, contract] == Enum.map(Landscape.documents(deployment), & &1.document)
      assert {domain["kind"], contract["kind"]} == {"domain", "contract"}
      assert Landscape.documents_json(without.id) == []
    end

    # #774's review: a redeploy sent every document to the database again, inside the decision's
    # transaction, for the conflict to discard.
    test "sends the database only the documents its application does not have yet", c do
      {:ok, _first} = deploy(c, [ledger_graph()])

      ref = make_ref()
      handler = "inserts-#{inspect(ref)}"
      :ok = :telemetry.attach(handler, [:ehos, :repo, :query], &__MODULE__.query/4, {self(), ref})

      try do
        assert {:ok, second} = deploy(c, [ledger_graph()])
        assert [%GraphDocument{}] = Landscape.documents(second)
      after
        :telemetry.detach(handler)
      end

      queries = received(ref)
      # The handler saw the decision's queries, the one asking which documents it has among them.
      assert Enum.any?(queries, &(&1 =~ ~r/^SELECT .* FROM "graph_documents"/))
      refute Enum.any?(queries, &String.starts_with?(&1, ~s(INSERT INTO "graph_documents")))
    end

    # #774's review: `carried_from:` is a promotion's, never a caller's of deploy/5, which since
    # #780 refuses any option it does not document.
    test "takes nothing a caller says it is carried from", c do
      {:ok, skipping} = deploy(c, [ledger_graph_of_version(2)])

      assert_raise ArgumentError, "deploy/5 takes no [:carried_from]", fn ->
        Deployments.deploy(c.admin, c.target, @image, File.read!(@v2),
          documents: [ledger_graph()],
          carried_from: skipping
        )
      end

      assert [_skipping] = Repo.all(Deployment)
      refute Repo.exists?(GraphDocument)
    end

    test "that brings none keeps none, and skipped none", c do
      assert {:ok, deployment} = Deployments.deploy(c.admin, c.target, @image, File.read!(@v2))

      assert Landscape.documents(deployment) == []
      assert Repo.reload!(deployment).graph_skipped_versions == []
      refute Repo.exists?(GraphDocument)
    end

    test "of another version keeps none of them, and names the number once", c do
      assert {:ok, deployment} =
               deploy(c, [
                 ledger_graph_of_version(2),
                 ledger_graph_of_version(2),
                 ledger_graph_of_version(3)
               ])

      assert Landscape.documents(deployment) == []
      assert Repo.reload!(deployment).graph_skipped_versions == [2, 3]
      refute Repo.exists?(GraphDocument)
    end

    test "of a domain in version 1 and version 2 keeps the first and names the second", c do
      assert {:ok, deployment} = deploy(c, [ledger_graph_of_version(2), ledger_graph()])

      assert [%GraphDocument{domain: "ledger"}] = Landscape.documents(deployment)
      assert Repo.reload!(deployment).graph_skipped_versions == [2]
    end
  end

  # D-134 (#884): a domain's contracts' documents, kept as the domain's is.
  describe "a deployment that brings its contracts' documents" do
    test "keeps each once with its kind and id, and names only the domain's", c do
      documents = [
        ledger_graph(),
        ledger_contract_graph("ledger.bookkeeping"),
        ledger_contract_graph("ledger.chart_of_accounts")
      ]

      assert {:ok, first} = deploy(c, documents)
      assert {:ok, second} = deploy(c, documents)

      assert [
               %GraphDocument{kind: "domain", name: nil, domain: "ledger"} = domain,
               %GraphDocument{kind: "contract", name: "ledger.bookkeeping", domain: "ledger"},
               %GraphDocument{
                 kind: "contract",
                 name: "ledger.chart_of_accounts",
                 domain: "ledger"
               }
             ] = kept = Landscape.documents(first)

      assert Landscape.documents(second) == kept
      assert Repo.aggregate(GraphDocument, :count) == 3

      named =
        Repo.all(
          from n in "graph_document_names",
            distinct: true,
            select: type(n.graph_document_id, :binary_id)
        )

      assert named == [domain.id]

      # An EHOS from before D-134 reads what a deployment carried from this table alone, and finds
      # only the domain's there.
      assert Repo.all(
               from c in "deployment_graph_documents",
                 where: c.deployment_id == type(^first.id, :binary_id),
                 select: type(c.graph_document_id, :binary_id)
             ) == [domain.id]
    end

    # #890's review: an EHOS from before the module was kept writes rows without it, while an
    # upgrade rolls or after a rollback; the database names it from the document all the same.
    test "names each document's domain module, whoever wrote the row", c do
      assert {:ok, _} = deploy(c, [ledger_graph(), ledger_contract_graph()])

      assert Repo.all(from g in GraphDocument, select: g.module) == [
               "Ledger.Domain",
               "Ledger.Domain"
             ]

      {:ok, application_id} =
        Ecto.UUID.dump(Repo.one(from(g in GraphDocument, limit: 1)).application_id)

      Repo.insert_all("graph_documents", [
        %{
          id: Ecto.UUID.bingenerate(),
          application_id: application_id,
          digest: "sha256:" <> String.duplicate("0", 64),
          domain: "ledger",
          document: %{"domain" => "Ledger.Domain"}
        }
      ])

      assert Repo.all(from g in GraphDocument, select: g.module) |> Enum.uniq() == [
               "Ledger.Domain"
             ]
    end

    test "a promotion's or a rotation's copy carries them all", c do
      assert {:ok, from} = deploy(c, [ledger_graph(), ledger_contract_graph()])
      assert {:ok, to} = deploy(c, [])

      assert Landscape.carry(from, to) == :ok
      assert Landscape.documents(to) == Landscape.documents(from)
      assert [%{kind: "domain"}, %{kind: "contract"}] = Landscape.documents(to)
    end

    test "names a contract by the domain its deployment carried, though it was kept under another",
         c do
      books =
        ledger_graph(fn document ->
          document |> Map.put("name", "ledger_books") |> put_in(["relations", "publishes"], [])
        end)

      assert {:ok, first} = deploy(c, [ledger_graph(), ledger_contract_graph()])
      assert {:ok, second} = deploy(c, [books, ledger_contract_graph()])

      assert [_, %{kind: "contract", domain: "ledger"}] = Landscape.documents(first)

      assert [_, %{kind: "contract", domain: "ledger_books"} = contract] =
               Landscape.documents(second)

      assert Repo.aggregate(from(g in GraphDocument, where: g.kind == "contract"), :count) == 1
      assert contract.digest == hd(tl(Landscape.documents(first))).digest
    end

    test "is refused, recorded, with nothing kept, for a contract its domain does not name", c do
      assert {:error, [reason]} = deploy(c, [ledger_graph(), ledger_contract_graph("ledger.tax")])

      assert reason =~
               ~s(graph document 2: the domain "ledger"'s graph document names no contract)

      assert [%Event{details: %{"refusals" => [^reason]}}] = refused()
      assert nothing_kept?()
    end
  end

  describe "a deployment refused for its graph documents keeps neither, and is recorded" do
    test "for a second document of version 1 for one domain", c do
      assert {:error, [reason]} = deploy(c, [ledger_graph(), ledger_graph()])
      assert reason =~ ~s(2 graph documents of version 1 describe the domain "ledger")

      assert [%Event{reason: "invalid", details: details}] = refused()
      assert details["refusals"] == [reason]
      # #774's review: the manifest is read by then, and names the application.
      assert details["application"] == "ledger"
      assert nothing_kept?()
    end

    # #774's review: the place a reason was given was added after it was cut.
    test "with reasons no longer than one may be, as the record keeps them", c do
      long = "other." <> String.duplicate("x", 400)

      publishing_another =
        ledger_graph(fn document ->
          # The publication ledger publishes, not one it only subscribes to.
          update_in(document, ["nodes", "publication"], fn publications ->
            Enum.map(publications, fn publication ->
              if publication["name"] == "ledger.month.booked.v1",
                do: Map.put(publication, "name", long),
                else: publication
            end)
          end)
        end)

      assert {:error, [_ | _] = reasons} =
               deploy(c, [ledger_graph_of_version(2), publishing_another])

      assert Enum.any?(reasons, &(&1 =~ "graph document 2: "))
      assert Enum.all?(reasons, &(String.length(&1) <= Document.max_reason_length()))

      assert [%Event{details: %{"refusals" => ^reasons}}] = refused()
    end

    # #774's review: what is not a list of bytes raised, and a route would answer 500.
    test "for documents that are not a list of bytes", c do
      for documents <- [
            nil,
            "{}",
            [ledger_graph(), %{"schema" => "eh_os_contract.graph.v1"}],
            [ledger_graph() | "an improper tail"]
          ] do
        assert {:error, [reason]} = deploy(c, documents)
        assert reason =~ "bytes"
      end

      assert length(refused()) == 4
      assert nothing_kept?()
    end

    test "for more documents than a deployment carries, skipped ones counted", c do
      documents = [
        ledger_graph() | List.duplicate(ledger_graph_of_version(2), Landscape.max_documents())
      ]

      assert {:error, [reason]} = deploy(c, documents)
      assert reason =~ "more than #{Landscape.max_documents()} graph documents"

      assert [%Event{}] = refused()
      assert nothing_kept?()
    end

    test "for a document of version 2 that holds a NUL", c do
      nul =
        ledger_graph(fn document ->
          Map.merge(document, %{"schema" => "eh_os_contract.graph.v2", "name" => "a\u0000b"})
        end)

      assert {:error, [reason]} = deploy(c, [ledger_graph(), nul])
      assert reason =~ "graph document 2: "
      assert reason =~ "NUL"

      assert [%Event{}] = refused()
      assert nothing_kept?()
    end

    test "for a document that publishes under another application's name", c do
      billing = graph_fixture("billing")

      assert {:error, [_ | _] = reasons} = deploy(c, [ledger_graph(), billing])
      assert Enum.all?(reasons, &String.starts_with?(&1, "graph document 2: "))

      assert [%Event{details: %{"refusals" => ^reasons}}] = refused()
      assert nothing_kept?()
    end
  end

  defp received(ref) do
    receive do
      {^ref, query} -> [query | received(ref)]
    after
      0 -> []
    end
  end

  def query(_event, _measurements, metadata, {test, ref}) do
    if self() == test, do: send(test, {ref, metadata.query})
  end
end
