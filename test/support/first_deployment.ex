defmodule Ehos.FirstDeployment do
  @moduledoc """
  The first client application, `ehos-ledger`, as Stage 5's closing tests deploy and call it
  (test/cluster/first_deployment_test.exs, test/cluster/governance_stopped_test.exs).

  `deploy!/0` deploys it through the functions the console calls, in the governance pod
  (test/support/cluster/first_deployment.exs): the environment `production`, bound to the chart's
  instance `shared`, the deployment, and a clerk and an auditor with a credential each; then waits
  until ledger's pods run the image. The application stays deployed afterwards, and the next
  call deploys it again: a new decision, whose spec differs only by its id, so nothing rolls out.
  The rest calls it at its address and reads its schema.

  The image is private on ghcr.io, so the cluster needs the pull credential docs/DEVELOPMENT.md
  ("A private registry") says how to create.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import Ehos.ClusterCase
  import ExUnit.Assertions, only: [flunk: 1]

  # ehos-ledger's CI on 341fc19 (run 36776955125) pushed this index, for linux/amd64 and arm64, and
  # published it with an `ehos.manifest/v1`. A deployment takes only a v2, which
  # `mix ehos_contract.manifest` does not write yet (D-52): the fixture is ehos-ledger's
  # `ehos.yaml` at that commit, its keys at their paths, with that v1's capabilities and roles as
  # its offers, both compared with it by hand on 1 October 2026. `mix ehos.server.check` deploys
  # the same on a server (#259), so both are kept in Ehos.Dev.ServerCheck.
  @image Ehos.Dev.ServerCheck.ledger_image()
  @manifest Ehos.Dev.ServerCheck.ledger_manifest()

  @script "test/support/cluster/first_deployment.exs"

  @environment "production"
  @env_namespace "ehos-env-production"
  @host "ledger.production.ehos.localhost"

  @doc "The image deployed, pinned by digest."
  @spec image() :: String.t()
  def image, do: @image

  @doc "The path of the manifest it is deployed with, an `ehos.manifest/v2`."
  @spec manifest() :: Path.t()
  def manifest, do: @manifest

  @doc "The environment it is deployed to."
  @spec environment() :: String.t()
  def environment, do: @environment

  @doc "That environment's namespace."
  @spec env_namespace() :: String.t()
  def env_namespace, do: @env_namespace

  @doc """
  Deploys ledger, binds a clerk and an auditor and issues each a credential, then waits until its
  pods run the image. Returns the deployment as the decision printed it, and each person's
  `subject`, `token` and `capabilities`.
  """
  @spec deploy!() :: %{deployment: map(), clerk: map(), auditor: map()}
  def deploy! do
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

    _ready =
      kubectl!(["-n", @env_namespace, "rollout", "status", "deployment/ledger", "--timeout=6m"])

    # On a cluster that ran an earlier image, its pods go once the new ones are ready, and the
    # operator may not have applied the new spec when the rollout above returned.
    await("ledger did not run #{@image} alone", 180, fn -> serving_pods() != [] end)

    context
  end

  @doc """
  Every pod of ledger's workload that is not finished, the grants Job's left out: once each runs
  the image, ready, and none is going. Empty until then, and while kubectl fails.
  """
  @spec serving_pods() :: [map()]
  def serving_pods do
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

  @doc "Records a new entry at ledger's address with `token`, or none: its status and body."
  @spec record_entry(String.t() | nil) :: {pos_integer(), term()}
  def record_entry(token) do
    entry = "entry-#{System.unique_integer([:positive])}"
    command(token, "ledger.record_entry", %{entry_id: entry, amount: 100})
  end

  @doc """
  Sends a command to ledger at its address, `host` (production's by default), through the
  cluster's ingress at this machine's port 443, with that server name, verified against the
  cluster's CA (D-62). Traefik answers its own 404 until it has read the route, 503 while the
  Service has no ready endpoint, 502 while it still sends to a pod that is gone, and serves its own
  certificate for a moment after the route's Secret appears: those are retried, a minute at most.
  Any other answer or error is not, since ledger may have decided the command. A 502 can also follow
  a command that a pod shutting down received: the retry sends the same body, `entry_id` included.
  """
  @spec command(String.t() | nil, String.t(), map(), String.t()) :: {pos_integer(), term()}
  def command(token, capability, body, host \\ @host) do
    auth = if token, do: [auth: {:bearer, token}], else: []

    response =
      Req.post!(
        "https://127.0.0.1:#{cluster().https_port}/api/commands/#{capability}",
        [
          json: body,
          headers: [host: host],
          connect_options: [hostname: host, transport_opts: [cacertfile: ca_file()]],
          retry: &before_ledger?/2,
          retry_delay: 1_000,
          max_retries: 60,
          retry_log_level: false,
          receive_timeout: 10_000
        ] ++ auth
      )

    if before_ledger?(nil, response),
      do: flunk("#{host} was not routed to its application within a minute: #{response.status}")

    {response.status, response.body}
  end

  defp before_ledger?(_request, %Req.Response{status: 404, body: "404 page not found" <> _}),
    do: true

  # Traefik's text for a Service with no endpoint, as its empty backend and its load balancer say it.
  defp before_ledger?(_request, %Req.Response{status: 503, body: body}) when is_binary(body),
    do: String.starts_with?(body, ["Service Unavailable", "no available server"])

  # #1425: a pod replaced, Traefik still sends to the old one's address for a moment, and answers
  # with its own text, which ledger never answers. Traefik answers the same when a pod closes the
  # connection after it took the request, which a retry then sends again.
  defp before_ledger?(_request, %Req.Response{status: 502, body: "Bad Gateway" <> _}), do: true

  # The handshake failed, so nothing was sent: Traefik's own certificate, or no connection at all.
  defp before_ledger?(_request, %Req.TransportError{reason: reason}),
    do: match?({:tls_alert, _alert}, reason) or reason == :econnrefused

  defp before_ledger?(_request, _other), do: false

  @doc """
  Rows of `query` against the chart's instance `shared`, read in its pod as PostgreSQL's own
  superuser: each row as a JSON object, so NULL stays nil and no column is split on a separator.
  """
  @spec shared_rows(String.t()) :: [map()]
  def shared_rows(query), do: instance_rows("shared", query)

  @doc """
  Rows of `query` against the chart's `instance`, as `shared_rows/1` reads them: `trial` holds the
  candidates' schemas (D-108).
  """
  @spec instance_rows(String.t(), String.t()) :: [map()]
  def instance_rows(instance, query) do
    output =
      kubectl_stdout!([
        "-n",
        "ehos-data",
        "exec",
        "#{instance}-1",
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

    for line <- String.split(output, "\n", trim: true), do: Jason.decode!(line)
  end
end
