defmodule Ehos.UtilityServiceRegistrationTest do
  # D-175: a manifest that offers nothing registers a utility service, and the kind its first
  # manifest gave a name is kept: a manifest of the other kind under it is refused wherever a
  # manifest is taken.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.{Application, EhosYaml, Manifest}
  alias Ehos.Audit.Event
  alias Ehos.Deployments

  @moduletag evidence: "D-175"

  @image "ghcr.io/acme/invoice-pdf@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    name = "invoice-pdf-#{System.unique_integer([:positive])}"
    %{admin: Scope.for_person(administrator), name: name, environment: environment_fixture()}
  end

  defp service(name) do
    %{
      "schema" => "ehos.manifest/v9",
      "ehos_yaml" => "ehos.yaml/v8",
      "kind" => "service",
      "application" => name,
      "serves" => [%{"name" => "http", "port" => 8080}],
      "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"}
    }
  end

  defp application(name), do: rename_manifest(manifest_fixture(), name)

  defp application_v2(name) do
    "test/support/fixtures/manifests/ledger.v2.json"
    |> File.read!()
    |> Jason.decode!()
    |> rename_manifest_v2(name)
  end

  defp submit(scope, document), do: Applications.submit_manifest(scope, Jason.encode!(document))

  defp refusals(name) do
    Repo.all(
      from e in Event,
        where:
          e.action == "manifest.submit" and e.outcome == :refused and
            e.details["application"] == ^name,
        select: e.reason
    )
  end

  test "the first manifest of a utility service registers it as one", c do
    assert {:ok, version, :created} = submit(c.admin, service(c.name))
    assert Applications.get_application_by_name(c.name) == version.application
    assert version.application.kind == :service

    assert {:ok, known, :known} = submit(c.admin, service(c.name))
    assert known.id == version.id
  end

  test "an application's manifest under a utility service's name is refused, and recorded", c do
    {:ok, _version, :created} = submit(c.admin, service(c.name))

    assert submit(c.admin, application(c.name)) ==
             {:error,
              [
                "kind: #{c.name} is registered as a utility service, and the manifest is an " <>
                  "application's. A registered name never changes its kind"
              ]}

    assert refusals(c.name) == ["invalid"]
    assert %Application{kind: :service} = Applications.get_application_by_name(c.name)
  end

  test "a utility service's manifest under an application's name is refused", c do
    {:ok, _version, :created} = submit(c.admin, application(c.name))

    assert submit(c.admin, service(c.name)) ==
             {:error,
              [
                "kind: #{c.name} is registered as an application, and the manifest is a " <>
                  "utility service's. A registered name never changes its kind"
              ]}
  end

  # D-175 (#1599): deployed as an application is, and the operator told what it is.
  test "a utility service is deployed, its spec saying its kind and asking for no data", c do
    mock_apply_application_ok()
    test = self()

    expect(Ehos.Deployments.ClusterMock, :apply_deployment, fn spec ->
      send(test, {:written, spec})
      :ok
    end)

    service = Jason.encode!(service(c.name))
    assert {:ok, %{refusals: []}} = Deployments.preview(c.admin, c.environment, service)
    assert {:ok, _deployment} = Deployments.deploy(c.admin, c.environment, @image, service)

    assert_receive {:written, spec}
    assert spec["kind"] == "service"
    refute Map.has_key?(spec, "data")
    assert %Application{kind: :service} = Applications.get_application_by_name(c.name)
  end

  # D-175 (#1619): its hosts reach the cluster as an application's do, for its own proxy.
  test "a utility service that names a host outside is deployed with the hosts in its spec", c do
    mock_apply_application_ok()
    test = self()

    expect(Ehos.Deployments.ClusterMock, :apply_deployment, fn spec ->
      send(test, {:written, spec})
      :ok
    end)

    hosts =
      c.name
      |> service()
      |> Map.put("needs", %{"egress" => [%{"host" => "api.office.example.org", "port" => 443}]})
      |> Jason.encode!()

    assert {:ok, %{refusals: [], egress: [%{host: "api.office.example.org", port: 443}]}} =
             Deployments.preview(c.admin, c.environment, hosts)

    assert {:ok, _deployment} = Deployments.deploy(c.admin, c.environment, @image, hosts)
    assert_receive {:written, %{"kind" => "service", "egress" => egress}}
    assert egress == [%{"host" => "api.office.example.org", "port" => 443}]
  end

  test "an application's manifest under a utility service's name is refused by a deployment", c do
    {:ok, _version, :created} = submit(c.admin, service(c.name))

    refused = Jason.encode!(application_v2(c.name))

    reason =
      "kind: #{c.name} is registered as a utility service, and the manifest is an " <>
        "application's. A registered name never changes its kind"

    assert Deployments.deploy(c.admin, c.environment, @image, refused) == {:error, [reason]}
    assert {:ok, preview} = Deployments.preview(c.admin, c.environment, refused)
    assert reason in preview.refusals
  end

  # A name a deployment found unknown may be registered as the other kind before the deployment
  # records its version, by a submission that no lock of the deployment holds back.
  test "a version of the other kind recorded for a decision is refused, not raised", c do
    {:ok, _version, :created} = submit(c.admin, service(c.name))
    {:ok, parsed} = application_v2(c.name) |> Jason.encode!() |> Manifest.parse()

    assert Applications.record_version(c.admin, parsed) ==
             {:error,
              [
                "kind: #{c.name} is registered as a utility service, and the manifest is an " <>
                  "application's. A registered name never changes its kind"
              ]}
  end

  # #1591: a deployment of a name EHOS does not know yet locks no row of it, and a submission
  # takes no environment lock, so the other kind can be registered between the decision's checks
  # and its record. The decision's own check, run under the environment's lock just before the
  # version is recorded, registers it there.
  test "a deployment that meets a registration of the other kind is refused, not raised", c do
    # An application that needs no database, so nothing binds it there.
    {:ok, parsed} =
      c.name |> application_v2() |> Map.put("needs", %{}) |> Jason.encode!() |> Manifest.parse()

    candidate = %Ehos.Deployments.Deployment{id: Ecto.UUID.generate()}

    registered_meanwhile = fn _environment ->
      {:ok, _version, :created} = submit(c.admin, service(c.name))
      :ok
    end

    reason =
      "kind: #{c.name} is registered as a utility service, and the manifest is an " <>
        "application's. A registered name never changes its kind"

    assert Ehos.Audit.decide(c.admin, "deployment.deploy", [], fn ->
             Deployments.decide_promoted(
               c.admin,
               c.admin,
               c.environment,
               @image,
               parsed,
               [
                 in_force: nil,
                 assistant_in_force: nil,
                 ei_export_in_force: nil,
                 in_force_deployment: nil
               ],
               candidate,
               registered_meanwhile
             )
           end) == {:error, [reason]}

    assert Repo.all(
             from e in Event,
               where: e.action == "deployment.deploy",
               select: {e.outcome, e.reason, e.details["refusals"]}
           ) == [{:refused, "invalid", [reason]}]

    # No version and no deployment of the application. The utility service is gone too, but only
    # because this test registers it inside the decision's transaction: in the race it is another
    # submission's, which stays.
    assert Applications.get_application_by_name(c.name) == nil
    assert Repo.aggregate(Ehos.Deployments.Deployment, :count) == 0
  end

  test "a person who may not deploy the name there is refused for that, before its kind", c do
    {:ok, _version, :created} = submit(c.admin, application(c.name))
    {:ok, other, :created} = submit(c.admin, application(c.name <> "-other"))
    deployer = person_fixture()
    bind_role(deployer, "ehos.application_administrator", {:application, other.application_id})

    service = Jason.encode!(service(c.name))

    assert Deployments.deploy(Scope.for_person(deployer), c.environment, @image, service) ==
             {:error, :forbidden}
  end

  # The checking page takes a paste of any length: only a document a manifest may be is decoded to
  # tell its schema, and a larger one is read as ehos.yaml, which refuses it by its size alone.
  test "a document larger than a manifest is not decoded to tell its schema" do
    padding = String.duplicate("a", Applications.max_manifest_bytes())
    document = ~S({"schema":"ehos.manifest\/v9","pad":") <> padding <> ~S("})

    assert {:error, [%{path: "", line: nil, message: message}]} =
             Applications.check_document(document)

    assert message ==
             "the file is #{byte_size(document)} bytes; at most #{EhosYaml.max_bytes()} are read"
  end

  # D-50: a person who may register nothing is refused before the file is read, even to tell a
  # manifest from an ehos.yaml, and the refusal is recorded once.
  test "an upload by a person who may register nothing is refused and recorded once", c do
    person = person_fixture()
    file = "schema: ehos.yaml/v8\nkind: service\napplication: #{c.name}\n"

    assert Applications.submit_file(Scope.for_person(person), file) == {:error, :forbidden}

    assert Repo.all(
             from e in Event,
               where: e.action == "manifest.submit" and e.actor_id == ^person.id,
               select: {e.outcome, e.reason}
           ) == [{:refused, "forbidden"}]
  end
end
