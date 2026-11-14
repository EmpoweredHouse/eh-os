defmodule Ehos.Cluster.UtilityServiceTest do
  # D-175 (#1599), on the local cluster: a utility service, an image with no Elixir
  # (test/apps/converter), is deployed to an ephemeral environment of its own and promoted to
  # production by the paths an application takes; its log lines are read through EHOS's API under
  # its name; and its pod, marked as a utility service's, opens no connection to another pod of its
  # environment, while it still resolves names and is reached by the environment's pods until a
  # service agreement admits only its callers (step 5 of docs/plans/utility-services.md).
  #
  # Production is `services`, an environment of its own, so that the other tests keep theirs. The
  # service's ephemeral environment counts against the installation's six (D-98) while the module
  # runs, and is removed when it ends.
  use Ehos.ClusterCase, async: false

  alias Ehos.Dev.Cluster

  @moduletag timeout: :timer.minutes(20)
  @moduletag evidence: "D-175"
  @moduletag :tmp_dir

  @script "test/support/cluster/utility_service.exs"
  @marker "UTILITY_SERVICE"
  @source "test/apps/converter"
  # The ephemeral environment `candidate_in` (test/support/cluster/environment.exs) deploys to.
  @ephemeral "converter-candidate"
  @production "services"
  @label "ehos.empowered.house/kind"

  setup_all do
    cluster = Cluster.parse_config(File.read!(Cluster.config_file()))

    {:ok, digest} =
      Cluster.build_and_push(cluster, "converter", Ehos.Dev.path(@source), [])

    image = "#{cluster.registry}:#{cluster.registry_port}/converter@#{digest}"

    on_exit(fn ->
      with %{"refused" => reason} <-
             governance_eval!(@script, @marker, action: "remove", ephemeral: @ephemeral) do
        IO.warn("#{@ephemeral} was not removed, and the next run uses it again: #{reason}")
      end
    end)

    promoted =
      governance_eval!(@script, @marker,
        action: "promote",
        ehos_yaml: File.read!(Path.join(@source, "ehos.yaml")),
        image: image,
        production: @production
      )

    await_deployment(promoted["production"], "active", 600)

    %{promoted: promoted, digest: digest, namespace: "ehos-env-#{@production}"}
  end

  test "is deployed as a utility service, and promoted to production from the same digest",
       %{promoted: promoted, digest: digest, namespace: ns} do
    assert promoted["kind"] == "service"
    assert promoted["promotion"]["state"] == "approved"
    assert promoted["candidate"]["image_digest"] == digest
    assert promoted["production"]["image_digest"] == digest

    [pod] = pods(ns)
    labels = pod["metadata"]["labels"]

    assert labels[@label] == "service"
    assert labels["ehos.empowered.house/application"] == "converter"

    [status] = pod["status"]["containerStatuses"]
    assert String.ends_with?(status["imageID"], "@" <> digest)
  end

  test "its log lines are read through EHOS's API, under its name", %{
    promoted: promoted,
    namespace: ns,
    tmp_dir: dir
  } do
    service = service_ip!(ns)
    # Random and of one length, so no line of an earlier run holds it, even as a prefix.
    marker = "convert-" <> Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)

    # A pod of the environment calls it, as an application would: reached until step 5.
    output =
      probe(ns, service, 8080, dir, %{},
        script: """
        exec 3<>/dev/tcp/#{service}/8080
        printf 'POST /convert HTTP/1.0\\r\\nx-request-id: #{marker}\\r\\ncontent-length: #{byte_size(marker)}\\r\\n\\r\\n#{marker}' >&3
        cat <&3
        """
      )

    assert output =~ String.upcase(marker)

    logs = "/api/v1/applications/converter/environments/#{@production}/logs"

    await("the converter's lines could not be read through EHOS", 180, fn ->
      # This run's line alone: the environment keeps the lines of earlier runs.
      case request(logs <> "?since=1h&grep=#{marker}",
             headers: [{"authorization", "Bearer #{promoted["token"]}"}]
           ) do
        {:ok, %{status: 200, body: %{"lines" => [_ | _] = lines}}} ->
          Enum.all?(lines, &(&1["fields"]["ehos.application"] == "converter"))

        _other ->
          false
      end
    end)
  end

  test "its pod resolves names and reaches no other pod of its environment, which another pod does",
       %{namespace: ns, tmp_dir: dir} do
    target = listener!(ns, dir)

    # The positive control: a pod of the environment that is not a utility service's reaches it.
    assert probe(ns, target, 8080, dir) =~ "reached"

    [pod] = pods(ns)

    {output, _status} =
      kubectl([
        "-n",
        ns,
        "exec",
        pod["metadata"]["name"],
        "-c",
        "app",
        "--",
        "python3",
        "-c",
        """
        import socket
        socket.getaddrinfo("kubernetes.default.svc.cluster.local", 443)
        print("dns-ok")
        try:
            socket.create_connection(("#{target}", 8080), timeout=3).close()
            print("reached")
        except OSError:
            print("blocked")
        """
      ])

    assert output =~ "dns-ok"
    assert output =~ "blocked"
    refute output =~ "reached"
  end

  # Admission holds the label as it holds the application's: a pod that sets it would lose its
  # rule to the environment's pods, and one that drops it would gain it.
  test "nobody but the operator's workloads' controllers sets or drops the label", %{
    namespace: ns,
    tmp_dir: dir
  } do
    [pod] = pods(ns)

    labelled =
      plain_pod(
        pod,
        "labelled-#{System.unique_integer([:positive])}",
        %{@label => "service"}
      )

    {refused, status} =
      kubectl(["-n", ns, "create", "--dry-run=server", "-f", write!(labelled, dir)])

    assert status != 0
    assert refused =~ "ValidatingAdmissionPolicy 'ehos-environment-labels'"

    {refused, status} =
      kubectl([
        "-n",
        ns,
        "label",
        "pod",
        pod["metadata"]["name"],
        "#{@label}-",
        "--dry-run=server"
      ])

    assert status != 0
    assert refused =~ "ValidatingAdmissionPolicy 'ehos-environment-labels'"
  end

  defp pods(ns) do
    kubectl!([
      "-n",
      ns,
      "get",
      "pods",
      "-l",
      "ehos.empowered.house/application=converter,app.kubernetes.io/component=workload",
      "--field-selector=status.phase=Running",
      "-o",
      "json"
    ])
    |> Jason.decode!()
    |> Map.fetch!("items")
  end

  defp service_ip!(ns) do
    [pod] = pods(ns)
    pod["status"]["podIP"]
  end

  # Another pod of the environment that listens on 8080: the converter's own image, as a plain pod
  # with no workload's labels, deleted when the test ends.
  defp listener!(ns, dir) do
    [pod] = pods(ns)
    name = "listener-#{System.unique_integer([:positive])}"
    manifest = plain_pod(pod, name, %{})

    kubectl!(["-n", ns, "create", "-f", write!(manifest, dir)])
    on_exit(fn -> kubectl(["-n", ns, "delete", "pod", name, "--wait=false"]) end)

    await("the listener in #{ns} did not run", 120, fn ->
      kubectl!(["-n", ns, "get", "pod", name, "-o", "jsonpath={.status.podIP}"])
      |> last_line() != ""
    end)

    # Its rules are in place a moment after it starts (G-23), and it listens once Python has.
    Process.sleep(5_000)
    kubectl!(["-n", ns, "get", "pod", name, "-o", "jsonpath={.status.podIP}"]) |> last_line()
  end

  # A pod of the converter's image, restricted, with `labels`, as `pod` pulls and schedules it.
  defp plain_pod(pod, name, labels) do
    [container] = pod["spec"]["containers"]

    %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{"name" => name, "labels" => labels},
      "spec" =>
        %{
          "automountServiceAccountToken" => false,
          "securityContext" => %{
            "runAsNonRoot" => true,
            "runAsUser" => 65_534,
            "seccompProfile" => %{"type" => "RuntimeDefault"}
          },
          "containers" => [
            %{
              "name" => "converter",
              "image" => container["image"],
              "resources" => %{
                "requests" => %{"cpu" => "10m", "memory" => "32Mi", "ephemeral-storage" => "16Mi"},
                "limits" => %{"memory" => "128Mi", "ephemeral-storage" => "64Mi"}
              },
              "securityContext" => %{
                "allowPrivilegeEscalation" => false,
                "readOnlyRootFilesystem" => true,
                "capabilities" => %{"drop" => ["ALL"]}
              }
            }
          ]
        }
        |> Map.merge(Map.take(pod["spec"], ["imagePullSecrets", "priorityClassName"]))
    }
  end
end
