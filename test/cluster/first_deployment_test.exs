defmodule Ehos.Cluster.FirstDeploymentTest do
  # Stage 5, step 6c: the first client application, `ehos-ledger`, deployed by EHOS from the image
  # its own CI built and pushed, pinned by digest, and called at its address with credentials EHOS
  # issued (D-52, D-55, D-56). Step 8's closing test grows from this one.
  #
  # The image is private on ghcr.io, so the cluster needs the pull credential
  # docs/DEVELOPMENT.md ("A private registry") says how to create. Before the tests, EHOS deploys it
  # through the functions the console calls (test/support/cluster/first_deployment.exs): the
  # environment `production`, bound to the chart's instance `shared`, the deployment, and a clerk
  # and an auditor with a credential each. The application stays deployed afterwards, as Stage 4's
  # `ledger` does, and the next run deploys it again.
  #
  # Not async: pulling the image and running its migration take a while, which the other cluster
  # tests' load would only stretch.
  use Ehos.ClusterCase, async: false

  alias Ehos.Applications.Manifest

  @moduletag timeout: :timer.minutes(15)

  # ehos-ledger's CI on 341fc19 (run 36776955125) pushed this index, for linux/amd64 and arm64, and
  # published it with an `ehos.manifest/v1`. A deployment takes only a v2, which
  # `mix eh_os_contract.manifest` does not write yet (D-52): the fixture is ehos-ledger's
  # `ehos.yaml` at that commit, its keys at their paths, with that v1's capabilities and roles as
  # its offers, both compared with it by hand on 1 October 2026.
  @image "ghcr.io/empoweredhouse/ehos-ledger@sha256:a31af83691f19fb994c49bc1f5a6460fc6e735dd2b63e1ed6048fba91046ad89"
  @manifest "test/support/fixtures/manifests/ledger.v2.json"

  @script "test/support/cluster/first_deployment.exs"
  @deployments "test/support/cluster/deployments.exs"

  @environment "production"
  @env_namespace "ehos-env-production"
  @host "ledger.production.ehos.localhost"
  @schema "ehos_ledger_production"

  setup_all do
    require_pull_credential!(@image)

    deployed =
      governance_eval!(@script, "FIRST_DEPLOYMENT",
        manifest: File.read!(@manifest),
        image: @image,
        run: System.system_time(:millisecond)
      )

    # Matched without printing it: what does not match would show the credentials in CI's log.
    context =
      case deployed do
        %{"deployment" => deployment, "clerk" => clerk, "auditor" => auditor} ->
          %{deployment: deployment, clerk: clerk, auditor: auditor}

        other ->
          flunk("#{@script} printed #{inspect(Map.keys(other))}, not deployment, clerk, auditor")
      end

    # The installation's credential, copied into the environment, which the kubelet pulls with.
    await(
      "#{@env_namespace} has no ehos-pull: run mix ehos.cluster deploy once " <>
        "ehos-pull-credential exists (docs/DEVELOPMENT.md, \"A private registry\")",
      60,
      fn ->
        match?({_output, 0}, kubectl(["-n", @env_namespace, "get", "secret", "ehos-pull"]))
      end
    )

    # The operator makes the workload once the binding's roles, schema and grants are in place, then
    # the kubelet pulls the image and the migration runs as the schema's owner. A pull or a
    # migration that fails ends the rollout at its progress deadline, which says why.
    await("the operator did not make ledger's workload", 300, fn ->
      match?({_output, 0}, kubectl(["-n", @env_namespace, "get", "deployment", "ledger"]))
    end)

    kubectl!(["-n", @env_namespace, "rollout", "status", "deployment/ledger", "--timeout=6m"])

    # On a cluster that ran an earlier image, its pods go once the new ones are ready, and the
    # operator may not have applied the new spec when the rollout above returned.
    await("ledger did not run #{@image} alone", 180, fn -> serving_pods() != [] end)

    context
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

  # EHOS

  # Every pod of ledger's workload that is not finished, the grants Job's left out: once each runs
  # the image, ready, and none is going. Empty until then, and while kubectl fails.
  defp serving_pods do
    {output, status} =
      kubectl([
        "-n",
        @env_namespace,
        "get",
        "pods",
        "-l",
        "ehos.empowered.house/application=ledger,!job-name",
        "--field-selector=status.phase!=Failed,status.phase!=Succeeded",
        "-o",
        "json"
      ])

    pods =
      with 0 <- status,
           {:ok, %{"items" => items}} <- Jason.decode(output),
           do: items,
           else: (_ -> [])

    serving? = fn pod ->
      [app] = pod["spec"]["containers"]
      statuses = pod["status"]["containerStatuses"] || []

      is_nil(pod["metadata"]["deletionTimestamp"]) and app["image"] == @image and
        Enum.any?(statuses, &(&1["name"] == "app" and &1["ready"]))
    end

    if pods != [] and Enum.all?(pods, serving?), do: pods, else: []
  end

  defp json!(args), do: args |> kubectl!() |> Jason.decode!()

  # ledger, at its address

  defp record_entry(token) do
    entry = "entry-#{System.unique_integer([:positive])}"
    command(token, "ledger.record_entry", %{entry_id: entry, amount: 100})
  end

  # Through the cluster's ingress at this machine's port 443, with the server name of the
  # application's address, verified against the cluster's CA (D-62). Traefik answers its own 404
  # until it has read the route, and 503 while the Service has no ready endpoint, and serves its
  # own certificate for a moment after the route's Secret appears: those are retried, a minute at
  # most. Any other answer or error is not, since ledger may have decided the command.
  defp command(token, capability, body) do
    auth = if token, do: [auth: {:bearer, token}], else: []

    response =
      Req.post!(
        "https://127.0.0.1:#{cluster().https_port}/api/commands/#{capability}",
        [
          json: body,
          headers: [host: @host],
          connect_options: [hostname: @host, transport_opts: [cacertfile: ca_file()]],
          retry: &before_ledger?/2,
          retry_delay: 1_000,
          max_retries: 60,
          retry_log_level: false,
          receive_timeout: 10_000
        ] ++ auth
      )

    if before_ledger?(nil, response),
      do: flunk("#{@host} was not routed to ledger within a minute: #{response.status}")

    {response.status, response.body}
  end

  defp before_ledger?(_request, %Req.Response{status: 404, body: "404 page not found" <> _}),
    do: true

  # Traefik's text for a Service with no endpoint, as its empty backend and its load balancer say it.
  defp before_ledger?(_request, %Req.Response{status: 503, body: body}) when is_binary(body),
    do: String.starts_with?(body, ["Service Unavailable", "no available server"])

  # The handshake failed, so nothing was sent: Traefik's own certificate, or no connection at all.
  defp before_ledger?(_request, %Req.TransportError{reason: reason}),
    do: match?({:tls_alert, _alert}, reason) or reason == :econnrefused

  defp before_ledger?(_request, _other), do: false

  # The data, read in the instance's pod as PostgreSQL's own superuser: each row as a JSON object,
  # so NULL stays nil and no column is split on a separator.
  defp shared_rows(query) do
    output =
      kubectl!([
        "-n",
        "ehos-data",
        "exec",
        "shared-1",
        "-c",
        "postgres",
        "--",
        "psql",
        "--dbname=apps",
        "--no-align",
        "--tuples-only",
        "--quiet",
        "--command",
        "SELECT row_to_json(r) FROM (#{query}) r"
      ])

    # kubectl merges its warnings into the output; a row is a line holding a JSON object.
    for "{" <> _ = line <- String.split(output, "\n", trim: true), do: Jason.decode!(line)
  end
end
