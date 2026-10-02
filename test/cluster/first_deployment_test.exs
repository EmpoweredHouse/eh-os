defmodule Ehos.Cluster.FirstDeploymentTest do
  # Stage 5's closing test (TESTING.md, "What closes each stage"), with
  # governance_stopped_test.exs: the first client application, `ehos-ledger`, deployed by EHOS from
  # the image its own CI built and pushed, pinned by digest, and called at its address with
  # credentials EHOS issued (D-52, D-55, D-56); and a deployment whose need cannot be bound refused
  # before anything reaches the cluster (FM-28).
  #
  # Before the tests, EHOS deploys it through the functions the console calls (Ehos.FirstDeployment):
  # the environment `production`, bound to the chart's instance `shared`, the deployment, and a
  # clerk and an auditor with a credential each. The application stays deployed afterwards, as
  # Stage 4's `ledger` does, and the next run deploys it again.
  #
  # Not async: pulling the image and running its migration take a while, which the other cluster
  # tests' load would only stretch.
  use Ehos.ClusterCase, async: false

  import Ehos.FirstDeployment

  alias Ehos.Applications.Manifest

  @moduletag timeout: :timer.minutes(15)

  @image Ehos.FirstDeployment.image()
  @manifest Ehos.FirstDeployment.manifest()
  @deployments "test/support/cluster/deployments.exs"

  @environment Ehos.FirstDeployment.environment()
  @schema "ehos_ledger_production"

  # An environment with no resource bound, made by the FM-28 test and kept for the next run.
  @unbound "unbound"

  setup_all do
    deploy!()
  end

  @tag evidence: "D-52"
  test "the decision recorded the image by digest and both of the manifest's digests", %{
    deployment: deployment
  } do
    {:ok, parsed} = Manifest.parse(File.read!(@manifest))
    [_name, digest] = String.split(@image, "@")

    assert deployment["state"] == "activating"
    assert deployment["image"] == @image
    assert deployment["image_digest"] == digest
    assert deployment["manifest_digest"] == parsed.digest
    assert deployment["authority_digest"] == parsed.authority_digest
    assert deployment["object"] == "ledger-#{@environment}"
  end

  # D-65: the governance plane's poller reads the operator's status. Deploying the same image again
  # is a new decision, whose spec differs only by its id, so nothing rolls out.
  @tag evidence: "D-65"
  test "the deployment becomes active once its pods run its digest, and the next one supersedes it",
       %{deployment: deployment} do
    await_deployment(deployment, "active", 60)

    again =
      governance_eval!(@deployments, "DEPLOYMENTS",
        action: "deploy",
        environment: @environment,
        image: @image,
        manifest: File.read!(@manifest)
      )

    await_deployment(again, "active", 60)
    assert deployment_states([deployment])[deployment["id"]]["state"] == "superseded"
  end

  @tag evidence: "D-52"
  test "the pod runs the image the decision recorded, pulled from ghcr.io by its digest" do
    [_name, digest] = String.split(@image, "@")

    assert [_one | _more] = pods = serving_pods()

    for pod <- pods do
      assert pod["spec"]["imagePullSecrets"] == [%{"name" => "ehos-pull"}]
      [status] = for s <- pod["status"]["containerStatuses"], s["name"] == "app", do: s
      assert String.ends_with?(status["imageID"], "@" <> digest)
    end
  end

  @tag evidence: "D-56"
  test "its database is the schema #{@schema}, which its migration made as the schema's owner" do
    spec =
      json!(["-n", namespace(), "get", "ehosdeployment", "ledger-#{@environment}", "-o", "json"])

    assert spec["spec"]["data"]["schema"] == @schema

    tables =
      shared_rows(
        "SELECT tablename, tableowner FROM pg_tables WHERE schemaname = '#{@schema}' " <>
          "ORDER BY tablename"
      )

    assert %{"tablename" => "eh_os_contract_auth_decisions"} in Enum.map(
             tables,
             &Map.take(&1, ["tablename"])
           )

    assert tables |> Enum.map(& &1["tableowner"]) |> Enum.uniq() == ["#{@schema}_owner"]
  end

  test "at its address, a call without a credential is refused before anything is decided" do
    count = "SELECT count(*) AS decisions FROM #{@schema}.eh_os_contract_auth_decisions"
    before = shared_rows(count)

    assert {401, %{"error" => "no_credential"}} = record_entry(nil)
    assert shared_rows(count) == before
  end

  @tag evidence: "FM-21"
  test "at its address, the clerk's credential records an entry and the auditor's is refused, each decision in its schema",
       %{clerk: clerk, auditor: auditor} do
    assert clerk["capabilities"] == ["ledger.record_entry"]
    assert auditor["capabilities"] == ["ledger.flag_entry"]

    assert {200, %{"events" => [%{"type" => "entries.recorded"}]}} =
             record_entry(clerk["token"])

    assert {403, %{"refused" => "missing_capability"}} = record_entry(auditor["token"])

    for {person, outcome} <- [{clerk, "allowed"}, {auditor, "refused"}] do
      assert [%{"outcome" => ^outcome}] =
               shared_rows(
                 "SELECT outcome FROM #{@schema}.eh_os_contract_auth_decisions " <>
                   "WHERE subject = #{sql_literal(person["subject"])} " <>
                   "AND capability = 'ledger.record_entry'"
               )
    end
  end

  # FM-28: refused before anything reaches the cluster, not found broken at boot.
  @tag evidence: "FM-28"
  test "a deployment whose database its environment cannot bind is refused and recorded, and nothing reaches the cluster" do
    refused =
      governance_eval!(@deployments, "DEPLOYMENTS",
        action: "unbound",
        environment: @unbound,
        image: @image,
        manifest: File.read!(@manifest)
      )

    assert refused["refusal"] == "unbound"
    assert refused["event"]["reason"] == "unbound"
    assert ["needs.database: " <> why] = refused["event"]["details"]["needs"]
    assert why =~ "#{@unbound} has no resource bound for a postgres database"
    assert refused["deployments"] == 0

    assert {_output, status} =
             kubectl(["-n", namespace(), "get", "ehosdeployment", "ledger-#{@unbound}"])

    assert status != 0

    workloads =
      kubectl!(["-n", "ehos-env-#{@unbound}", "get", "deployments,jobs,pods", "-o", "name"])

    assert String.split(workloads, "\n", trim: true)
           |> Enum.filter(&String.contains?(&1, "/")) == []
  end

  defp json!(args), do: args |> kubectl!() |> Jason.decode!()
end
