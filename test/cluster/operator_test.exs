defmodule Ehos.Cluster.OperatorTest do
  # D-26: the operator opens no port; D-28: it owns the status of EHOS objects.
  use Ehos.ClusterCase, async: true

  @moduletag :tmp_dir

  @tag evidence: "D-26"
  test "nothing listens in the operator's pod" do
    # Column 4 is the state; 0A is a listening TCP socket.
    tcp =
      for [_slot, local, _remote, "0A" | _rest] <- sockets(["tcp", "tcp6"]), do: local

    # A UDP socket bound with no peer (remote port 0) receives from anyone. A connected one, such
    # as a DNS lookup's, has a peer and answers only it.
    udp =
      for [_slot, local, remote | _rest] <- sockets(["udp", "udp6"]),
          String.ends_with?(remote, ":0000"),
          do: local

    assert tcp == []
    assert udp == []
  end

  @tag evidence: "D-26"
  test "no Service selects the operator" do
    services = kubectl!(["-n", namespace(), "get", "services", "-o", "json"]) |> Jason.decode!()

    selectors = for service <- services["items"], do: service["spec"]["selector"] || %{}

    refute Enum.any?(selectors, &(&1["app.kubernetes.io/component"] == "operator"))
  end

  # The positive control for the governance plane's refusal: the same question, asked for the
  # operator, is answered yes.
  @tag evidence: "D-28"
  test "the operator may write the status of EHOS objects" do
    operator = service_account("operator")

    for resource <- ehos_resources() do
      assert can_i?(operator, "patch", resource, namespace(), subresource: "status"),
             "the operator may not patch #{resource}/status"
    end
  end

  @tag evidence: "D-28"
  test "an EhosEnvironment receives its observed generation and Ready from the operator", %{
    tmp_dir: dir
  } do
    name = "cluster-test-#{System.unique_integer([:positive])}"
    path = Path.join(dir, "environment.json")
    File.write!(path, Jason.encode!(environment(name)))

    kubectl!(["-n", namespace(), "apply", "-f", path])

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])
    end)

    status = await_status(name, 30)

    assert status["observedGeneration"] == 1

    # D-143 (#1013): the operator also says whether it clamped the quota, beside Ready.
    assert %{"reason" => reason} = Enum.find(status["conditions"], &(&1["type"] == "Ready"))
    # D-55: realised, or on its way; never the Stage 3 placeholder.
    assert reason != "NotImplemented"
  end

  # The socket table rows of the operator's pod, from /proc/net/<protocol>, split into columns.
  defp sockets(protocols) do
    paths = for protocol <- protocols, do: "/proc/net/" <> protocol

    kubectl_stdout!(["-n", namespace(), "exec", "deploy/ehos-operator", "--", "cat" | paths])
    |> String.split("\n", trim: true)
    |> Enum.map(&String.split/1)
  end

  # Polls the object's status once a second, up to `seconds` times, until the operator has written
  # the generation it reconciled and Ready. Its first status may have neither (#2025).
  defp await_status(name, seconds) do
    Enum.find_value(1..seconds, fn attempt ->
      if attempt > 1, do: Process.sleep(1_000)

      status = read_status(name)
      if reconciled?(status), do: status
    end) ||
      flunk(
        "the operator wrote no observed generation and Ready on #{name} within #{seconds} s; " <>
          "its status: #{inspect(read_status(name))}"
      )
  end

  # Standard output alone: kubectl's warnings go to stderr, which would break the JSON.
  defp read_status(name) do
    args = ["-n", namespace(), "get", "ehosenvironment", name, "-o", "jsonpath={.status}"]

    case kubectl_stdout!(args) do
      "" -> %{}
      status -> Jason.decode!(status)
    end
  end

  defp reconciled?(%{"observedGeneration" => _generation, "conditions" => conditions})
       when is_list(conditions),
       do: Enum.any?(conditions, &(&1["type"] == "Ready"))

  defp reconciled?(_status), do: false
end
