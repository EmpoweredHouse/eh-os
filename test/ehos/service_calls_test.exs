defmodule Ehos.ServiceCallsTest do
  # D-175: an application that asks for a utility service reaches production only where the service
  # runs: the promotion's request and approval are refused, before anything reaches the cluster,
  # while the service has no active deployment there (#1706). In an ephemeral environment of its own, where no
  # utility service runs, it is deployed and given no address.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Deployments
  alias Ehos.Deployments.{Calling, Deployment, Promotion}
  alias Ehos.Environments.Templates
  alias Ehos.Promotions
  alias Ehos.Services.Agreements

  @moduletag evidence: "D-175"
  @moduletag :capture_log

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/acme/office@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    requester = person_fixture()
    bind_role(requester, "ehos.administrator")
    approver = person_fixture()
    bind_role(approver, "ehos.administrator")

    mock_apply_application_ok()
    mock_environment_status_not_found()
    mock_apply_environment_ok()
    test = self()

    stub(Ehos.Deployments.ClusterMock, :apply_deployment, fn spec ->
      send(test, {:written, spec})
      :ok
    end)

    admin = Scope.for_person(requester)

    {:ok, template} =
      Templates.create(admin, %{"name" => "sandbox-#{System.unique_integer([:positive])}"})

    {:ok, _} =
      Ehos.Resources.bind_template(admin, template, resource_fixture(serves: :non_production))

    %{
      admin: admin,
      approver: Scope.for_person(approver),
      template: template,
      production: environment_fixture(%{type: "production"}),
      service: "invoice-pdf-#{System.unique_integer([:positive])}",
      caller: "office-#{System.unique_integer([:positive])}"
    }
  end

  defp service_manifest(name) do
    Jason.encode!(%{
      "schema" => "ehos.manifest/v9",
      "ehos_yaml" => "ehos.yaml/v8",
      "kind" => "service",
      "application" => name,
      "serves" => [%{"name" => "http", "port" => 8080}],
      "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"}
    })
  end

  defp caller_manifest(name, service) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> rename_manifest_v2(name)
    |> Map.merge(%{
      "schema" => "ehos.manifest/v9",
      "ehos_yaml" => "ehos.yaml/v8",
      "needs" => %{"services" => [%{"name" => service}]}
    })
    |> Jason.encode!()
  end

  # A candidate of `name`, deployed and running in an ephemeral environment of its own;
  # `submitted` is `:known` for a manifest submitted before.
  defp candidate(c, name, manifest, submitted \\ :created) do
    {:ok, _version, ^submitted} = Applications.submit_manifest(c.admin, manifest)

    {:ok, ephemeral} =
      Ehos.EnvironmentLifecycle.create_ephemeral(c.admin, %{
        "name" => "try-#{System.unique_integer([:positive])}",
        "application" => name,
        "template" => c.template.name
      })

    {:ok, deployment} = Deployments.deploy(c.admin, ephemeral, @image, manifest)
    activated(deployment)
  end

  defp activated(deployment) do
    object = %{
      deployment.object => %{
        "metadata" => %{"name" => deployment.object, "generation" => 1},
        "spec" => deployment.spec,
        "status" => %{
          "deployment" => deployment.id,
          "image" => deployment.image_digest,
          "conditions" => [
            %{"type" => "Available", "status" => "True", "reason" => "Available"},
            %{"type" => "Progressing", "status" => "True", "reason" => "NewReplicaSetAvailable"}
          ]
        }
      }
    }

    _moved = Deployments.reconcile(object, pending_after: 30_000)
    %Deployment{state: :active} = Repo.reload!(deployment)
  end

  defp promoted(c, name, candidate) do
    {:ok, promotion} = Promotions.request(c.admin, name, candidate.id, c.production.name)
    # #1706: an application that asks for a utility service is deployed in production only beside
    # an active deployment of it, so what a promotion deploys is moved to active as the poller would.
    with {:ok, %{deployment: %Deployment{} = deployed}} = approved <-
           Promotions.approve(c.approver, promotion.id) do
      activated(deployed)
      approved
    end
  end

  test "an application is deployed in an ephemeral environment of its own, with no address", c do
    candidate(c, c.caller, caller_manifest(c.caller, c.service))

    assert_received {:written, spec}
    assert spec["services"] == [c.service]
    refute Map.has_key?(spec, "calls")
  end

  # D-175, "Not designed": a service agreement holds in the environment it was given in, and an
  # ephemeral environment holds none (D-98), so a candidate deployed there after its application's
  # service agreement holds in production is given no address. Nor is it admitted: the service's
  # rule names its callers by label and no namespace (Ehos.Operator.WorkloadTest), so it admits no
  # pod of another environment's namespace.
  test "a candidate is given no address in an ephemeral environment while its application's " <>
         "service agreement holds in production",
       c do
    service = candidate(c, c.service, service_manifest(c.service))
    {:ok, %Promotion{deployment: service_there}} = promoted(c, c.service, service)
    first = candidate(c, c.caller, caller_manifest(c.caller, c.service))
    {:ok, %Promotion{deployment: caller_there}} = promoted(c, c.caller, first)

    {:ok, _agreement} =
      Agreements.agree(
        c.admin,
        service_there.application_id,
        caller_there.application_id,
        c.production.id
      )

    links = Calling.links()

    assert %{"calls" => [%{"service" => service_name}]} =
             Calling.with_calls(caller_there.spec, caller_there, links)

    assert service_name == c.service

    assert Calling.with_calls(service_there.spec, service_there, links)["callers"] == [c.caller]

    flush_written()
    next = candidate(c, c.caller, caller_manifest(c.caller, c.service), :known)
    %{environment: ephemeral} = Repo.preload(next, :environment)

    assert_received {:written, spec}
    assert {spec["application"], spec["environment"]} == {c.caller, ephemeral.name}
    assert spec["services"] == [c.service]
    refute Map.has_key?(spec, "calls")
  end

  test "a promotion of an application that asks for a utility service not deployed there is refused",
       c do
    caller = candidate(c, c.caller, caller_manifest(c.caller, c.service))
    flush_written()

    reason =
      "needs.services: the utility service #{c.service} is not deployed in " <>
        "#{c.production.name}. Promote it to #{c.production.name} first, or remove it from " <>
        "needs.services"

    assert Promotions.request(c.admin, c.caller, caller.id, c.production.name) ==
             {:error, {:would_be_refused, [reason]}}

    service = candidate(c, c.service, service_manifest(c.service))
    assert {:ok, %Promotion{state: :approved}} = promoted(c, c.service, service)
    flush_written()

    assert {:ok, %Promotion{state: :approved}} = promoted(c, c.caller, caller)
    assert_received {:written, %{"application" => application, "services" => [_asked]}}
    assert application == c.caller
  end

  # #1706: a caller deployed beside the service's first rollout would lose the address if that
  # rollout failed, so it waits until the service's deployment there is active.
  test "a promotion of an application is refused while the utility service is rolling out there",
       c do
    caller = candidate(c, c.caller, caller_manifest(c.caller, c.service))
    service = candidate(c, c.service, service_manifest(c.service))
    {:ok, request} = Promotions.request(c.admin, c.service, service.id, c.production.name)

    {:ok, %Promotion{deployment: rolling_out}} = Promotions.approve(c.approver, request.id)
    assert rolling_out.state in [:pending, :activating]
    flush_written()

    reason =
      "needs.services: the utility service #{c.service} is still rolling out in " <>
        "#{c.production.name}. Ask again once the deployment of #{c.service} there is " <>
        "active"

    assert Promotions.request(c.admin, c.caller, caller.id, c.production.name) ==
             {:error, {:would_be_refused, [reason]}}

    activated(rolling_out)
    assert {:ok, %Promotion{state: :approved}} = promoted(c, c.caller, caller)
  end

  # #1706: a newer deployment of the service, failed or still rolling out, leaves the earlier one
  # active, which still lets a caller in.
  test "a promotion of an application goes through beside an earlier active deployment of the " <>
         "utility service, while a newer one rolls out or failed",
       c do
    caller = candidate(c, c.caller, caller_manifest(c.caller, c.service))
    service = candidate(c, c.service, service_manifest(c.service))
    {:ok, %Promotion{deployment: active}} = promoted(c, c.service, service)
    {:ok, request} = Promotions.request(c.admin, c.service, service.id, c.production.name)
    {:ok, %Promotion{deployment: newer}} = Promotions.approve(c.approver, request.id)
    assert {Repo.reload!(active).state, newer.state in [:pending, :activating]} == {:active, true}
    flush_written()

    assert {:ok, %Promotion{state: :requested} = rolling} =
             Promotions.request(c.admin, c.caller, caller.id, c.production.name)

    Repo.update_all(from(d in Deployment, where: d.id == ^newer.id), set: [state: :failed])
    assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.approver, rolling.id)
  end

  test "an approval is refused when the utility service is gone since the request", c do
    caller = candidate(c, c.caller, caller_manifest(c.caller, c.service))
    service = candidate(c, c.service, service_manifest(c.service))
    {:ok, %Promotion{deployment: in_production}} = promoted(c, c.service, service)
    {:ok, promotion} = Promotions.request(c.admin, c.caller, caller.id, c.production.name)
    flush_written()

    Repo.update_all(from(d in Deployment, where: d.id == ^in_production.id),
      set: [state: :withdrawn]
    )

    assert {:error, [reason]} = Promotions.approve(c.approver, promotion.id)
    assert reason =~ "needs.services: the utility service #{c.service} is not deployed in"
    refute_received {:written, _spec}
  end

  defp flush_written do
    receive do
      {:written, _spec} -> flush_written()
    after
      0 -> :ok
    end
  end
end
