defmodule Ehos.Cluster.FirstDeploymentTest do
  # Stage 5's closing test (TESTING.md, "What closes each stage"), with
  # governance_stopped_test.exs: the first client application, `ehos-ledger`, deployed by EHOS from
  # the image its own CI built and pushed, pinned by digest, and called at its address with
  # credentials EHOS issued (D-52, D-55, D-56); and a deployment whose need cannot be bound refused
  # before anything reaches the cluster (FM-28). It also holds what Stage 4's closing test showed of
  # an application built on ehos-contract and nothing else does: a grant gives what its role binds
  # (P-6), and a credential EHOS did not issue for it is refused by the application itself (FM-19).
  #
  # Before the tests, EHOS deploys it through the functions the console calls (Ehos.FirstDeployment):
  # the environment `production`, bound to the chart's instance `shared`, the deployment, and a
  # clerk and an auditor with a credential each. The application stays deployed afterwards, and the
  # next run deploys it again.
  #
  # Not async: pulling the image and running its migration take a while, which the other cluster
  # tests' load would only stretch.
  use Ehos.ClusterCase, async: false

  import Ehos.FirstDeployment

  alias Ehos.Applications.Manifest
  alias Ehos.Credentials
  alias Ehos.Credentials.Keys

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

  # D-65: the governance plane's poller reads the operator's status. Promoting the same candidate
  # again is a new decision (D-105), whose spec differs only by its id, so nothing rolls out.
  @tag evidence: "D-65"
  test "the deployment becomes active once its pods run its digest, and the next one supersedes it",
       %{deployment: deployment} do
    # DO NOT MERGE (#2797): a state it never reaches, to show what a failed wait prints.
    await_deployment(deployment, "failed", 60)

    %{deployment: again} = Ehos.FirstDeployment.deploy!()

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
    # The P-6 test records with the same people, in either order: each call adds one row.
    before = Map.new([clerk, auditor], &{&1, record_entry_outcomes(&1)})

    assert {200, %{"events" => [%{"type" => "entries.recorded"}]}} =
             record_entry(clerk["token"])

    assert {403, %{"refused" => "missing_capability"}} = record_entry(auditor["token"])

    for {person, outcome} <- [{clerk, "allowed"}, {auditor, "refused"}] do
      assert record_entry_outcomes(person) -- before[person] == [outcome]
    end
  end

  @tag evidence: "P-6"
  test "at its address, a grant holds what was bound and nothing more: the auditor may flag an entry, not record one",
       %{clerk: clerk, auditor: auditor} do
    assert auditor["capabilities"] == ["ledger.flag_entry"]
    entry = "entry-#{System.unique_integer([:positive])}"

    assert {200, _recorded} =
             command(clerk["token"], "ledger.record_entry", %{entry_id: entry, amount: 100})

    assert {200, _flagged} = command(auditor["token"], "ledger.flag_entry", %{entry_id: entry})
    assert {403, %{"refused" => "missing_capability"}} = record_entry(auditor["token"])
  end

  # FM-19 asks for these refused while the governance plane is down. ledger refuses them itself,
  # from EHOS's keys, and asks EHOS nothing; governance_stopped_test.exs (in the full run, D-183)
  # shows the same ledger deciding with the governance plane at zero. Here, in the core, the
  # refusals are what a pull request must not weaken.
  @refusals ~w(expired unknown_key bad_signature wrong_audience)

  @tag evidence: "FM-19"
  test "at its address, expired, foreign-signed and other-audience credentials are refused by ledger itself, with no row",
       %{clerk: clerk} do
    # ledger's pods outlive a run on a cluster that is kept, and a run just before this one may
    # have logged the same refusals: each reason is counted before the requests and after them.
    # The window starts 30 s early, for a node whose clock is behind this one's, as a desktop's VM
    # can be.
    since =
      DateTime.utc_now()
      |> DateTime.add(-30)
      |> DateTime.truncate(:second)
      |> DateTime.to_iso8601()

    refused_before = refusals(since)
    %{current: ehos_key} = Keys.from_pems([signing_key_pem()])
    {:ok, claims} = Joken.peek_claims(clerk["token"])
    now = System.os_time(:second)
    before = decisions(clerk["subject"])

    # EHOS's own key, and a lifetime that ended five minutes ago.
    expired = sign(%{claims | "iat" => now - 900, "exp" => now - 300}, ehos_key.signer)
    assert {401, %{"error" => "expired"}} = record_entry(expired)

    # A key EHOS never published, under its own id.
    %{current: foreign} = Keys.generate()
    assert {401, %{"error" => "unknown_key"}} = record_entry(sign(claims, foreign.signer))

    # A key EHOS never published, under the id of EHOS's key.
    {_fields, private} = JOSE.JWK.to_map(foreign.jwk)
    impostor = Joken.Signer.create("Ed25519", private, %{"kid" => ehos_key.kid})
    assert {401, %{"error" => "bad_signature"}} = record_entry(sign(claims, impostor))

    # EHOS's own key, for EHOS's own API rather than ledger.
    other_audience = sign(%{claims | "aud" => Credentials.ehos_audience()}, ehos_key.signer)
    assert {401, %{"error" => "wrong_audience"}} = record_entry(other_audience)

    # A credential that does not verify names nobody, so it gets no row; the plug logs its reason.
    assert decisions(clerk["subject"]) == before

    # Each reason logged once more than before the requests: a log line may reach kubectl late.
    await("ledger did not log each refusal's reason", 30, fn ->
      refused = refusals(since)
      Enum.all?(@refusals, &(refused[&1] > refused_before[&1]))
    end)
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

  defp record_entry_outcomes(person) do
    rows =
      shared_rows(
        "SELECT outcome FROM #{@schema}.eh_os_contract_auth_decisions " <>
          "WHERE subject = #{sql_literal(person["subject"])} " <>
          "AND capability = 'ledger.record_entry'"
      )

    for %{"outcome" => outcome} <- rows, do: outcome
  end

  # How often ledger's pods logged each of FM-19's reasons since `since`, from every pod's whole
  # log: with a selector, kubectl prints only each pod's last ten lines.
  defp refusals(since) do
    logs =
      kubectl!([
        "-n",
        env_namespace(),
        "logs",
        "-l",
        "ehos.empowered.house/application=ledger,!job-name",
        "-c",
        "app",
        "--tail=-1",
        "--since-time=#{since}"
      ])

    Map.new(@refusals, fn reason ->
      {reason,
       length(String.split(logs, "eh_os_contract_auth refused a credential: #{reason}")) - 1}
    end)
  end

  defp json!(args), do: args |> kubectl!() |> Jason.decode!()

  defp decisions(subject) do
    shared_rows(
      "SELECT count(*) AS decisions FROM #{@schema}.eh_os_contract_auth_decisions " <>
        "WHERE subject = #{sql_literal(subject)} AND capability = 'ledger.record_entry'"
    )
  end

  # The key EHOS signs credentials with, as the governance plane reads it from its Secret.
  defp signing_key_pem do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "secret",
      "ehos-governance-signing-keys",
      "-o",
      "jsonpath={.data.current\\.pem}"
    ])
    |> last_line()
    |> Base.decode64!()
  end

  defp sign(claims, signer) do
    {:ok, token, _claims} = Joken.encode_and_sign(claims, signer)
    token
  end
end
