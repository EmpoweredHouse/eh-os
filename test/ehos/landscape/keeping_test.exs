defmodule Ehos.Landscape.KeepingTest do
  # D-123's Confirmation, for what a deployment keeps of the graph documents it brings (#774): each
  # once per application and digest, the versions it skipped once each, and a set that is refused
  # refusing the deployment, recorded, with nothing kept. How one document is read is
  # `Ehos.Landscape.DocumentTest`'s; a promotion's copy and a teardown are in `Ehos.PromotionsTest`,
  # a rotation's copy in `Ehos.DeploymentSecretsTest`.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Mox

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
  @fixtures Path.join(Mix.Project.deps_paths()[:eh_os_contract_graph], "test/fixtures")

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    {:ok, version, :created} = Applications.submit_manifest(admin, File.read!(@v1))
    {:ok, _} = Applications.activate(admin, version, target)

    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)

    %{admin: admin, target: target}
  end

  defp ledger, do: @fixtures |> Path.join("domain.ledger.json") |> File.read!()
  defp of_version(n), do: ledger() |> Jason.decode!() |> version(n) |> Jason.encode!()
  defp version(document, n), do: Map.put(document, "schema", "eh_os_contract.graph.v#{n}")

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
      {:ok, kept} = Document.read("ledger", ledger())

      assert {:ok, first} = deploy(c, [ledger()])
      assert {:ok, second} = deploy(c, [ledger()])

      assert [%GraphDocument{} = document] = Repo.all(GraphDocument)
      assert document.digest == kept.digest
      assert document.domain == "ledger"
      assert document.document == kept.document
      assert document.application_id == first.application_id

      assert Landscape.documents(first) == [document]
      assert Landscape.documents(second) == [document]
      assert Repo.reload!(first).graph_skipped_versions == []
    end

    test "that brings none keeps none, and skipped none", c do
      assert {:ok, deployment} = Deployments.deploy(c.admin, c.target, @image, File.read!(@v2))

      assert Landscape.documents(deployment) == []
      assert Repo.reload!(deployment).graph_skipped_versions == []
      refute Repo.exists?(GraphDocument)
    end

    test "of another version keeps none of them, and names the number once", c do
      assert {:ok, deployment} = deploy(c, [of_version(2), of_version(2), of_version(3)])

      assert Landscape.documents(deployment) == []
      assert Repo.reload!(deployment).graph_skipped_versions == [2, 3]
      refute Repo.exists?(GraphDocument)
    end

    test "of a domain in version 1 and version 2 keeps the first and names the second", c do
      assert {:ok, deployment} = deploy(c, [of_version(2), ledger()])

      assert [%GraphDocument{domain: "ledger"}] = Landscape.documents(deployment)
      assert Repo.reload!(deployment).graph_skipped_versions == [2]
    end
  end

  describe "a deployment refused for its graph documents keeps neither, and is recorded" do
    test "for a second document of version 1 for one domain", c do
      assert {:error, [reason]} = deploy(c, [ledger(), ledger()])
      assert reason =~ ~s(2 graph documents of version 1 describe the domain "ledger")

      assert [%Event{reason: "invalid", details: %{"refusals" => [^reason]}}] = refused()
      assert nothing_kept?()
    end

    test "for more documents than a deployment carries, skipped ones counted", c do
      documents = [ledger() | List.duplicate(of_version(2), Landscape.max_documents())]

      assert {:error, [reason]} = deploy(c, documents)
      assert reason =~ "at most #{Landscape.max_documents()}"

      assert [%Event{}] = refused()
      assert nothing_kept?()
    end

    test "for a document of version 2 that holds a NUL", c do
      nul = ledger() |> Jason.decode!() |> version(2) |> Map.put("name", "a\u0000b")

      assert {:error, [reason]} = deploy(c, [ledger(), Jason.encode!(nul)])
      assert reason =~ "graph document 2: "
      assert reason =~ "NUL"

      assert [%Event{}] = refused()
      assert nothing_kept?()
    end

    test "for a document that publishes under another application's name", c do
      taxvision = @fixtures |> Path.join("domain.taxvision.json") |> File.read!()

      assert {:error, [_ | _] = reasons} = deploy(c, [ledger(), taxvision])
      assert Enum.all?(reasons, &String.starts_with?(&1, "graph document 2: "))

      assert [%Event{details: %{"refusals" => ^reasons}}] = refused()
      assert nothing_kept?()
    end
  end
end
