defmodule Ehos.Cluster.OperatorTest do
  # D-26: the operator opens no port; D-28: it owns the status of EHOS objects.
  use Ehos.ClusterCase, async: true

  @moduletag :tmp_dir

  @tag evidence: "D-26"
  test "nothing listens in the operator's pod" do
    sockets =
      kubectl!([
        "-n",
        namespace(),
        "exec",
        "deploy/ehos-operator",
        "--",
        "cat",
        "/proc/net/tcp",
        "/proc/net/tcp6"
      ])

    # Column 4 is the state; 0A is LISTEN.
    listening =
      for line <- String.split(sockets, "\n"),
          [_slot, local, _remote, "0A" | _rest] <- [String.split(line)],
          do: local

    assert listening == []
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

    assert can_i?(operator, "patch", "ehosenvironments", namespace(), subresource: "status")
  end

  @tag evidence: "D-28"
  test "an EhosEnvironment receives its observed generation from the operator", %{tmp_dir: dir} do
    name = "cluster-test-#{System.unique_integer([:positive])}"
    path = Path.join(dir, "environment.json")
    File.write!(path, Jason.encode!(environment(name)))

    kubectl!(["-n", namespace(), "apply", "-f", path])

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])
    end)

    status = await_status(name, 30)

    assert status["observedGeneration"] == 1

    assert [%{"type" => "Ready", "status" => "False", "reason" => "NotImplemented"}] =
             status["conditions"]
  end

  # Polls the object's status once a second until the operator has written it.
  defp await_status(name, attempts) do
    status =
      kubectl!(["-n", namespace(), "get", "ehosenvironment", name, "-o", "jsonpath={.status}"])

    cond do
      status != "" -> Jason.decode!(status)
      attempts > 1 -> Process.sleep(1_000) && await_status(name, attempts - 1)
      true -> flunk("the operator wrote no status on #{name} within 30 s")
    end
  end
end
