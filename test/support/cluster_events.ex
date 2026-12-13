defmodule Ehos.ClusterEvents do
  @moduledoc """
  Three applications made from the template, as the closing test of events between applications
  deploys and calls them (test/cluster/events_closing_test.exs), and the publisher as a candidate
  that the test of the MCP server reads through the `mcp` role (test/cluster/mcp_test.exs).

  `load!/1` takes what `mix ehos.events.apps` made (`Ehos.Dev.EventsApps`): from the directory
  `EHOS_EVENTS_APPS` names, where CI's job "Events applications" left it, or made here into the
  test's own directory without it. It pushes each image to the cluster's registry and reads each
  manifest and assistant document (D-214). `events-a` publishes the template's
  `events-a.entry_recorded.v1`, with `idempotent_on: [:entry_id]`; `events-b` and `events-c` each
  have a contract that subscribes to it. `events-c`'s manifest is given without its subscription, so
  its code asks for the event and its version in force is granted none.

  `deploy!/1` deploys the three to `production` through the governance plane
  (test/support/cluster/events.exs), each by a candidate that carries its assistant document and an
  approved promotion, and waits until each is active, its workload's pods run its image and its bus
  proxy is ready. The rest calls `events-a` at its address, publishes through its bus proxy, reads
  an application's inbox and log in its schema, and resets `events-a`'s relay.

  Nothing here prints a credential: a failure message reaches CI's log.
  """

  use Boundary, top_level?: true, check: [out: false]

  import Ehos.ClusterCase
  import ExUnit.Assertions, only: [flunk: 1]

  alias Ehos.Dev.Cluster
  alias Ehos.Dev.EventsApps
  alias Ehos.Operator.BusProxy

  @script "test/support/cluster/events.exs"

  @publisher "events-a"
  @granted "events-b"
  @refused "events-c"
  @applications [@publisher, @granted, @refused]

  @environment "production"
  @env_namespace "ehos-env-production"

  # The name a contract of the publisher relays its entries under, which a person resets.
  @relay "events-a.entries:relay:entry_recorded"
  # Each subscriber's engine consumer, as its manifest names it.
  @inbox "sightings:inbox:entry_seen"

  @typedoc "An application `load!/1` pushed: its image, its manifest and its assistant document."
  @type built() :: %{image: String.t(), manifest: map(), assistant: binary()}

  @doc "The application that publishes."
  @spec publisher() :: String.t()
  def publisher, do: @publisher

  @doc "The application whose subscription is granted."
  @spec granted() :: String.t()
  def granted, do: @granted

  @doc "The application whose code subscribes and whose version in force is granted nothing."
  @spec refused() :: String.t()
  def refused, do: @refused

  @doc "The environment the three are deployed to."
  @spec environment() :: String.t()
  def environment, do: @environment

  @doc "The ephemeral environment the publisher's candidate runs in (D-105)."
  @spec candidate_environment() :: String.t()
  def candidate_environment, do: @publisher <> "-candidate"

  @doc "The name the publisher publishes its entries under."
  @spec recorded() :: String.t()
  def recorded, do: @publisher <> ".entry_recorded.v1"

  @doc "The name the publisher publishes a flagged entry under, which nobody subscribes to."
  @spec flagged() :: String.t()
  def flagged, do: @publisher <> ".entry_flagged.v1"

  @doc """
  Pushes the three applications' images to the cluster's registry, from what
  `mix ehos.events.apps` made: in `EHOS_EVENTS_APPS`, or made now in `dir`. Answers each
  application's name with its image, by digest as the cluster pulls it, its manifest, decoded, and
  its assistant document, as `mix ehos_contract.assistant` wrote it.
  """
  @spec load!(Path.t()) :: %{String.t() => built()}
  def load!(dir) do
    made = made!(System.get_env("EHOS_EVENTS_APPS", ""), dir)
    cluster = cluster()
    loaded!(Path.join(made, EventsApps.saved()))

    Map.new(EventsApps.applications(), fn name ->
      digest =
        case Cluster.push_image(cluster, name, EventsApps.image(name), []) do
          {:ok, digest} -> digest
          {:error, reason} -> flunk("#{name}'s image was not pushed:\n#{reason}")
        end

      manifest = made |> Path.join(name <> ".manifest.json") |> File.read!() |> Jason.decode!()

      if manifest["application"] != name,
        do: flunk("#{name}'s manifest names #{inspect(manifest["application"])}")

      {name,
       %{
         image: "#{cluster.registry}:#{cluster.registry_port}/#{name}@#{digest}",
         manifest: granted_only(name, manifest),
         assistant: File.read!(Path.join(made, name <> ".assistant.json"))
       }}
    end)
  end

  # `docker load` gives the images the names the archive lists: an archive made elsewhere is
  # loaded only when it names the three images and nothing else, and holds no image without a name.
  defp loaded!(saved) do
    expected = Enum.sort(Enum.map(EventsApps.applications(), &EventsApps.image/1))

    named =
      case :erl_tar.extract(String.to_charlist(saved), [{:files, [~c"manifest.json"]}, :memory]) do
        {:ok, [{_name, json}]} ->
          json |> Jason.decode!() |> Enum.flat_map(&named/1) |> Enum.sort()

        other ->
          flunk("#{saved} holds no manifest.json: #{inspect(other)}")
      end

    if named != expected, do: flunk("#{saved} names #{inspect(named)}, not #{inspect(expected)}")

    case System.cmd("docker", ["load", "--input", saved], stderr_to_stdout: true) do
      {_output, 0} -> :ok
      {output, status} -> flunk("#{saved} was not loaded (#{status}):\n#{output}")
    end
  end

  # An image the archive gives no name counts as one not expected.
  defp named(%{"RepoTags" => [_tag | _more] = tags}), do: tags
  defp named(_image), do: [nil]

  defp made!("", dir) do
    Mix.Task.run("ehos.events.apps", [dir])
    dir
  end

  defp made!(made, _dir), do: made

  # D-41: what is in force grants; `events-c`'s version in force asks for nothing.
  defp granted_only(@refused, manifest),
    do: Map.update!(manifest, "needs", &Map.delete(&1, "subscribes"))

  defp granted_only(_name, manifest), do: manifest

  defp tail(output),
    do: output |> String.split("\n") |> Enum.take(-40) |> Enum.join("\n")

  @doc """
  The assistant document in force for each of `applications` in production, as EHOS keeps it
  (`Ehos.Deployments.assistant_document_in_force/2`): nil for one that opens nothing there.
  """
  @spec assistants_in_force([String.t()]) :: %{String.t() => map() | nil}
  def assistants_in_force(applications),
    do: governance_eval!(@script, "EVENTS", action: "assistant", applications: applications)

  @doc """
  Deploys `built` to production, then waits until each deployment is active, each workload's pods
  all run its image, ready, and each bus proxy is ready.
  """
  @spec deploy!(%{String.t() => built()}) :: [map()]
  def deploy!(built) do
    applications =
      for name <- @applications do
        %{image: image, manifest: manifest, assistant: assistant} = Map.fetch!(built, name)
        %{"image" => image, "manifest" => Jason.encode!(manifest), "assistant" => assistant}
      end

    deployed = governance_eval!(@script, "EVENTS", action: "deploy", applications: applications)

    for %{"application" => name} = deployment <- deployed do
      await_deployment(deployment, "active", 600)
      image = built |> Map.fetch!(name) |> Map.fetch!(:image)

      await("#{name}'s pods did not all run #{image}, ready", 360, fn ->
        serving?(name, image)
      end)

      await("#{name}'s bus proxy was not made", 180, fn ->
        match?(
          {_output, 0},
          kubectl(["-n", BusProxy.namespace(), "get", "deployment", proxy(name)])
        )
      end)

      _ready =
        kubectl!([
          "-n",
          BusProxy.namespace(),
          "rollout",
          "status",
          "deployment/#{proxy(name)}",
          "--timeout=3m"
        ])
    end

    deployed
  end

  @doc """
  Deploys `built`, the publisher, as a candidate in its ephemeral environment
  (`candidate_environment/0`) that carries `assistant`, its assistant document as JSON, and waits
  until it is active. Answers the deployment's id, its environment and its state, by name.
  """
  @spec candidate!(built(), binary()) :: map()
  def candidate!(%{image: image, manifest: manifest}, assistant) do
    application = %{
      "image" => image,
      "manifest" => Jason.encode!(manifest),
      "assistant" => assistant
    }

    governance_eval!(@script, "EVENTS", action: "candidate", application: application)
  end

  @doc """
  A person bound `<publisher>.clerk` in `environment`, who joined with `password`, for a test that
  types it on EHOS's log-in page. Answers the person's id, by name.
  """
  @spec reader!(String.t(), String.t(), String.t()) :: map()
  def reader!(email, password, environment) do
    governance_eval!(@script, "EVENTS",
      action: "reader",
      email: email,
      password: password,
      application: @publisher,
      environment: environment
    )
  end

  @doc """
  Removes the binding of `<publisher>.clerk` in `environment` from the person `person_id`, as the
  console removes one. Answers how many it removed.
  """
  @spec unbind!(String.t(), String.t()) :: non_neg_integer()
  def unbind!(person_id, environment) do
    %{"removed" => removed} =
      governance_eval!(@script, "EVENTS",
        action: "unbind",
        person_id: person_id,
        application: @publisher,
        environment: environment
      )

    removed
  end

  # Every pod of the workload that is not finished, its Jobs' left out, runs `image` and is ready.
  defp serving?(name, image) do
    {output, status} =
      kubectl([
        "-n",
        @env_namespace,
        "get",
        "pods",
        "-l",
        "ehos.empowered.house/application=#{name},!job-name",
        "--field-selector=status.phase!=Failed,status.phase!=Succeeded",
        "-o",
        "json"
      ])

    with 0 <- status,
         {:ok, %{"items" => [_one | _more] = pods}} <- Jason.decode(output) do
      Enum.all?(pods, fn pod ->
        app = Enum.find(pod["spec"]["containers"], &(&1["name"] == "app"))
        statuses = pod["status"]["containerStatuses"] || []

        is_nil(pod["metadata"]["deletionTimestamp"]) and app["image"] == image and
          Enum.any?(statuses, &(&1["name"] == "app" and &1["ready"]))
      end)
    else
      _not_yet -> false
    end
  end

  @doc "The Service and Deployment name of `application`'s bus proxy in `environment`."
  @spec proxy(String.t(), String.t()) :: String.t()
  def proxy(application, environment \\ @environment),
    do: BusProxy.name(%{application: application, environment: environment})

  @doc """
  A clerk's credential for the publisher in each of `environments`, issued now: it lives ten
  minutes (D-33).
  """
  @spec credentials([String.t()]) :: %{String.t() => String.t()}
  def credentials(environments) do
    governance_eval!(@script, "EVENTS",
      action: "credentials",
      application: @publisher,
      environments: environments,
      run: System.system_time(:millisecond)
    )
  end

  @doc """
  Records a new entry of `amount` at the publisher's address in `environment` with `token`.
  Answers its `entry_id`; fails the test unless the publisher decided it.
  """
  @spec record_entry!(String.t(), String.t(), pos_integer()) :: String.t()
  def record_entry!(token, environment \\ @environment, amount \\ 7) do
    entry = Ecto.UUID.generate()
    host = "#{@publisher}.#{environment}.ehos.localhost"

    case Ehos.FirstDeployment.command(
           token,
           "#{@publisher}.record_entry",
           %{entry_id: entry, amount: amount},
           host
         ) do
      {200, _decided} -> entry
      {status, body} -> flunk("#{host} answered #{status} to record_entry: #{inspect(body)}")
    end
  end

  @doc """
  Publishes `messages` through the publisher's bus proxy in production, as its adapter does
  (docs/bus-proxy.md): the status and the decoded body.
  """
  @spec publish([map()]) :: {pos_integer(), term()}
  def publish(messages) do
    with_port_forward(BusProxy.namespace(), "service/#{proxy(@publisher)}", BusProxy.port(), fn
      port ->
        response =
          Req.post!("http://127.0.0.1:#{port}/v1/publish",
            json: %{messages: messages},
            retry: false,
            receive_timeout: 60_000
          )

        {response.status, response.body}
    end)
  end

  @doc """
  The rows of `application`'s inbox in production: each message key its engine consumer took, with
  the message's id, oldest first.
  """
  @spec inbox(String.t()) :: [%{String.t() => String.t()}]
  def inbox(application) do
    Ehos.FirstDeployment.shared_rows("""
    SELECT key, message_id FROM #{schema(application)}.ehos_contract_inbox
    WHERE consumer = #{sql_literal(application <> "." <> @inbox)}
    ORDER BY received_at, key
    """)
  end

  @doc "The sightings `application` noted of `entry`, from its log."
  @spec sightings(String.t(), String.t()) :: non_neg_integer()
  def sightings(application, entry) do
    [%{"count" => count}] =
      Ehos.FirstDeployment.shared_rows("""
      SELECT count(*) FROM #{schema(application)}.ehos_contract_events
      WHERE type LIKE '%.sighting_noted' AND stream_id LIKE #{sql_literal("%:" <> entry)}
      """)

    count
  end

  defp schema(application), do: Ehos.Resources.schema_name(application, @environment)

  @doc """
  Waits until `application`'s inbox holds a message for each of `entries`, and answers the inbox.
  """
  @spec await_taken(String.t(), [String.t()], pos_integer()) :: [map()]
  def await_taken(application, entries, seconds \\ 120) do
    taken? =
      Enum.any?(1..seconds, fn attempt ->
        if attempt > 1, do: Process.sleep(1_000)
        Enum.all?(entries, &(sightings(application, &1) > 0))
      end)

    if not taken?,
      do:
        flunk("""
        #{application}'s inbox did not take #{inspect(entries)} within #{seconds} s
        #{on_the_way(application)}\
        """)

    inbox(application)
  end

  # The last lines of each workload and each bus proxy an entry passes on its way from the
  # publisher to `application`, for a reader to see where it stopped.
  defp on_the_way(application) do
    Enum.map_join([@publisher, application], "\n", fn name ->
      """
      #{name}'s workload:
      #{logs(@env_namespace, "deployment/#{name}", ["-c", "app"])}
      #{name}'s bus proxy:
      #{logs(BusProxy.namespace(), "deployment/#{proxy(name)}", [])}\
      """
    end)
  end

  @doc """
  The conditions and the last lines of the publisher's workload in its candidate environment, for a
  test's failure message.
  """
  @spec candidate_state() :: String.t()
  def candidate_state do
    namespace = "ehos-env-#{candidate_environment()}"

    {conditions, _status} =
      kubectl([
        "-n",
        namespace,
        "get",
        "deployment/#{@publisher}",
        "-o",
        "jsonpath={range .status.conditions[*]}{.type}={.status} {.reason}: {.message}{\"\\n\"}{end}"
      ])

    """
    #{@publisher}'s workload in #{candidate_environment()}:
    #{conditions}
    #{logs(namespace, "deployment/#{@publisher}", ["-c", "app"])}\
    """
  end

  defp logs(namespace, workload, container) do
    {output, _status} =
      kubectl(["-n", namespace, "logs", workload, "--tail=60" | container])

    redacted(output)
  end

  @doc """
  Resets the publisher's relay in production to the start of its log, as a person does after the
  server lost its stream (D-206), with `EhosContract.Subscription.rebuild/2` in the workload's own
  release: it publishes every entry again, under the same ids.
  """
  @spec reset_relay!() :: :ok
  def reset_relay! do
    code = """
    Application.load(:events_a)
    {:ok, :ok, _apps} =
      Ecto.Migrator.with_repo(EventsA.Repo, fn repo ->
        :ok = EhosContract.Subscription.rebuild(repo, #{inspect(@relay)})
      end)
    IO.puts("RELAY_RESET")
    """

    output =
      kubectl_stdout!([
        "-n",
        @env_namespace,
        "exec",
        "deployment/#{@publisher}",
        "-c",
        "app",
        "--",
        "/app/bin/events_a",
        "eval",
        code
      ])

    if not String.contains?(output, "RELAY_RESET"),
      do: flunk("events-a's relay was not reset:\n#{tail(output)}")

    :ok
  end
end
