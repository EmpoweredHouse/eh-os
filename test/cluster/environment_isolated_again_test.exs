defmodule Ehos.Cluster.EnvironmentIsolatedAgainTest do
  # D-148 (#923): Kubernetes 1.36 stops reading ehos-environment-isolated's parameters once the
  # policy is deleted and made again on a running API server, and refuses every pod in an
  # environment made afterwards, "no params found", until the API server restarts; 1.37 reads them
  # again. Here the policy and its binding are deleted and made again as the chart wrote them, and a
  # pod is asked for, with --dry-run=server, in an environment the operator makes afterwards.
  #
  # Not async: while the policy is gone, no environment's pods are held to their deny-by-default,
  # and a pod another test made then would be admitted unchecked.
  use Ehos.ClusterCase, async: false

  @moduletag :tmp_dir
  @moduletag evidence: "D-148"
  @moduletag timeout: :timer.minutes(3)

  @isolated "ehos-environment-isolated"

  test "a pod is admitted in an environment made after the isolation policy is made again", %{
    tmp_dir: dir
  } do
    policy = chart_object!("validatingadmissionpolicy", @isolated)
    binding = chart_object!("validatingadmissionpolicybinding", @isolated)

    # The chart's objects are put back whatever the test does, so the suite after it runs with the
    # isolation D-136 holds.
    on_exit(fn ->
      tmp =
        Path.join(System.tmp_dir!(), "ehos-isolated-again-#{System.unique_integer([:positive])}")

      File.mkdir_p!(tmp)

      for object <- [policy, binding] do
        kubectl(["apply", "-f", write!(object, tmp)])
      end

      File.rm_rf!(tmp)
    end)

    kubectl!(["delete", "validatingadmissionpolicybinding", @isolated, "--wait=true"])
    kubectl!(["delete", "validatingadmissionpolicy", @isolated, "--wait=true"])
    # The API server stops the parameters' cache a moment after the last policy reading them goes;
    # made again at once, the policy finds it still running.
    Process.sleep(5000)
    kubectl!(["create", "-f", write!(policy, dir)])
    kubectl!(["create", "-f", write!(binding, dir)])

    name = "cluster-test-isolated-#{System.unique_integer([:positive])}"
    managed = "ehos-env-" <> name
    kubectl!(["-n", namespace(), "apply", "-f", write!(environment(name), dir)])

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])
    end)

    await("#{managed}'s ehos-default-deny was not made", 60, fn ->
      match?({_output, 0}, kubectl(["-n", managed, "get", "networkpolicy", "ehos-default-deny"]))
    end)

    # The admission plugin takes a moment to load a policy made again; on 1.36 it never reads the
    # parameter, however long it is given.
    pod = pod()

    answer =
      Enum.reduce_while(1..30, nil, fn _attempt, _last ->
        case create_as(replicaset_controller(), managed, pod, dir) do
          :allowed ->
            {:halt, :allowed}

          other ->
            Process.sleep(1000)
            {:cont, other}
        end
      end)

    assert answer == :allowed,
           "a pod in #{managed} was refused 30 s after #{@isolated} was made again: " <>
             inspect(answer)
  end

  # The object as the chart wrote it, without what the API server adds, so it can be created again.
  defp chart_object!(kind, name) do
    kubectl_stdout!(["get", kind, name, "-o", "json"])
    |> Jason.decode!()
    |> Map.delete("status")
    |> update_in(["metadata"], &Map.take(&1, ["name", "labels", "annotations"]))
  end

  # A pod the restricted Pod Security profile admits, of EHOS's own image as the probes are (D-55
  # admits no other registry), which nothing but D-136's policy could refuse.
  defp pod do
    image =
      kubectl!([
        "-n",
        namespace(),
        "get",
        "deployment",
        "ehos-operator",
        "-o",
        "jsonpath={.spec.template.spec.containers[0].image}"
      ])
      |> last_line()

    %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{"name" => "isolated-again"},
      "spec" => %{
        "automountServiceAccountToken" => false,
        "securityContext" => %{
          "runAsNonRoot" => true,
          "runAsUser" => 65_534,
          "seccompProfile" => %{"type" => "RuntimeDefault"}
        },
        "containers" => [
          %{
            "name" => "probe",
            "image" => image,
            "command" => ["true"],
            "resources" => %{
              "requests" => %{"cpu" => "10m", "memory" => "32Mi", "ephemeral-storage" => "16Mi"},
              "limits" => %{"memory" => "128Mi", "ephemeral-storage" => "64Mi"}
            },
            "securityContext" => %{
              "allowPrivilegeEscalation" => false,
              "capabilities" => %{"drop" => ["ALL"]}
            }
          }
        ]
      }
    }
  end
end
