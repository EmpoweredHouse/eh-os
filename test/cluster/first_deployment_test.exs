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

  @moduletag timeout: :timer.minutes(12)

  # ehos-ledger's CI on 341fc19 (run 36776955125) pushed this index, for linux/amd64 and arm64, and
  # published it with an `ehos.manifest/v1`. A deployment takes only a v2, which
  # `mix eh_os_contract.manifest` does not write yet (D-52): the fixture is ehos-ledger's
  # `ehos.yaml` at that commit, its keys at their paths, with that v1's capabilities and roles as
  # its offers, both compared with it by hand on 1 October 2026.
  @image "ghcr.io/empoweredhouse/ehos-ledger@sha256:a31af83691f19fb994c49bc1f5a6460fc6e735dd2b63e1ed6048fba91046ad89"
  @manifest "test/support/fixtures/manifests/ledger.v2.json"

  @administrator "test/support/cluster/administrator.exs"
  @script "test/support/cluster/first_deployment.exs"

  @environment "production"
  @env_namespace "ehos-env-production"
  @host "ledger.production.ehos.localhost"
  @schema "ehos_ledger_production"

  setup_all do
    require_pull_credential!()
    deployed = deploy!()

    # The operator makes the workload once the binding's roles, schema and grants are in place, then
    # the kubelet pulls the image and the migration runs as the schema's owner.
    await("the operator did not make ledger's workload", 300, fn ->
      match?({_output, 0}, kubectl(["-n", @env_namespace, "get", "deployment", "ledger"]))
    end)

    kubectl!(["-n", @env_namespace, "rollout", "status", "deployment/ledger", "--timeout=6m"])

    deployed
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

  @tag evidence: "D-52"
  test "the pod runs the image the decision recorded, pulled from ghcr.io by its digest" do
    [_name, digest] = String.split(@image, "@")

    pods =
      json!([
        "-n",
        @env_namespace,
        "get",
        "pods",
        "-l",
        "ehos.empowered.house/application=ledger",
        "--field-selector=status.phase=Running",
        "-o",
        "json"
      ])

    assert [_one | _more] = pods["items"]

    for pod <- pods["items"] do
      [app] = pod["spec"]["containers"]
      assert app["image"] == @image
      assert pod["spec"]["imagePullSecrets"] == [%{"name" => "ehos-pull"}]

      [status] = for s <- pod["status"]["containerStatuses"], s["name"] == "app", do: s
      assert status["ready"]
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
    assert {401, %{"error" => "no_credential"}} = record_entry(nil)
  end

  @tag evidence: "FM-21"
  test "at its address, the clerk's credential records an entry and the auditor's is refused, each decision in its schema",
       %{clerk: clerk, auditor: auditor} do
    assert clerk["capabilities"] == ["ledger.record_entry"]
    assert auditor["capabilities"] == ["ledger.flag_entry"]

    assert {200, %{"events" => [%{"type" => "entries.entry_recorded"}]}} =
             record_entry(clerk["token"])

    assert {403, %{"refused" => "missing_capability"}} = record_entry(auditor["token"])

    for {person, outcome} <- [{clerk, "allowed"}, {auditor, "refused"}] do
      assert [%{"outcome" => ^outcome}] =
               shared_rows(
                 "SELECT outcome FROM #{@schema}.eh_os_contract_auth_decisions " <>
                   "WHERE subject = #{literal(person["subject"])} " <>
                   "AND capability = 'ledger.record_entry'"
               )
    end
  end

  # EHOS

  defp require_pull_credential! do
    case kubectl(["-n", namespace(), "get", "secret", "ehos-pull-credential", "-o", "name"]) do
      {_output, 0} ->
        :ok

      {_output, _status} ->
        flunk(
          "#{@image} is private: create the Secret ehos-pull-credential in #{namespace()}, then " <>
            "run mix ehos.cluster deploy (docs/DEVELOPMENT.md, \"A private registry\")"
        )
    end
  end

  # The script runs in the governance container, which holds the signing keys and reads
  # config/runtime.exs as the server does.
  defp deploy! do
    prelude = """
    manifest = #{inspect(File.read!(@manifest))}
    image = #{inspect(@image)}
    run = #{System.system_time(:millisecond)}
    """

    {output, status} =
      kubectl([
        "-n",
        namespace(),
        "exec",
        "deployment/ehos-governance",
        "-c",
        "governance",
        "--",
        "bin/ehos",
        "eval",
        prelude <> File.read!(@administrator) <> File.read!(@script)
      ])

    case {status, Regex.run(~r/^FIRST_DEPLOYMENT (.+)$/m, output, capture: :all_but_first)} do
      {0, [json]} ->
        %{"deployment" => deployment, "clerk" => clerk, "auditor" => auditor} =
          Jason.decode!(json)

        %{deployment: deployment, clerk: clerk, auditor: auditor}

      _failed ->
        flunk("EHOS did not deploy ehos-ledger (exit #{status}):\n#{redact(output)}")
    end
  end

  # What a failure prints can reach CI's log: never a credential or a sign-in link in it.
  defp redact(output) do
    output
    |> String.replace(~r/^FIRST_DEPLOYMENT .*$/m, "FIRST_DEPLOYMENT [redacted]")
    |> String.replace(~r/eyJ[\w-]+\.[\w-]+\.[\w-]+/, "[credential]")
    |> String.replace(~r{/people/log-in/\S+}, "/people/log-in/[token]")
  end

  defp json!(args), do: args |> kubectl!() |> Jason.decode!()

  # ledger, at its address

  defp record_entry(token) do
    entry = "entry-#{System.unique_integer([:positive])}"
    command(token, "ledger.record_entry", %{entry_id: entry, amount: 100})
  end

  # Through the cluster's ingress at this machine's port 443, with the server name of the
  # application's address, verified against the cluster's CA (D-62). Traefik answers 404 until it
  # has read the route, and serves its own certificate for a moment after the route's Secret
  # appears: both are waited out, a minute at most.
  defp command(token, capability, body) do
    auth = if token, do: [auth: {:bearer, token}], else: []

    call = fn ->
      Req.post(
        "https://127.0.0.1:#{cluster().https_port}/api/commands/#{capability}",
        [
          json: body,
          headers: [host: @host],
          connect_options: [hostname: @host, transport_opts: [cacertfile: ca_file()]],
          retry: false,
          receive_timeout: 10_000
        ] ++ auth
      )
    end

    response =
      Enum.find_value(1..60, fn attempt ->
        if attempt > 1, do: Process.sleep(1_000)

        case call.() do
          {:ok, %Req.Response{status: status} = response}
          when status not in [404, 502, 503, 504] ->
            response

          _not_yet ->
            nil
        end
      end) || flunk("#{@host} did not answer: #{inspect(call.())}")

    {response.status, response.body}
  end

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

  # Only ever given values EHOS issued (ids), quoted anyway.
  defp literal(value), do: "'" <> String.replace(value, "'", "''") <> "'"
end
