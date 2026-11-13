defmodule Ehos.UtilityServiceRegistrationTest do
  # D-175: a manifest that offers nothing registers a utility service, and the kind its first
  # manifest gave a name is kept: a manifest of the other kind under it is refused wherever a
  # manifest is taken.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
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
    assert %Application{kind: :service} = Applications.get_application_by_name(c.name)
    assert version.application.kind == :service

    assert {:ok, ^version, :known} = submit(c.admin, service(c.name))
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

  test "a utility service is not deployed yet, and an application's manifest under its name is refused",
       c do
    not_yet =
      "kind: EHOS does not deploy a utility service yet. Register it with its manifest, and " <>
        "deploy it once EHOS keeps its pods apart from the other pods of its environment"

    service = Jason.encode!(service(c.name))
    assert Deployments.deploy(c.admin, c.environment, @image, service) == {:error, [not_yet]}
    assert {:ok, %{refusals: [^not_yet]}} = Deployments.preview(c.admin, c.environment, service)
    assert Applications.get_application_by_name(c.name) == nil

    {:ok, _version, :created} = submit(c.admin, service(c.name))

    refused =
      "test/support/fixtures/manifests/ledger.v2.json"
      |> File.read!()
      |> Jason.decode!()
      |> rename_manifest_v2(c.name)
      |> Jason.encode!()

    reason =
      "kind: #{c.name} is registered as a utility service, and the manifest is an " <>
        "application's. A registered name never changes its kind"

    assert Deployments.deploy(c.admin, c.environment, @image, refused) == {:error, [reason]}
    assert {:ok, preview} = Deployments.preview(c.admin, c.environment, refused)
    assert reason in preview.refusals
  end
end
