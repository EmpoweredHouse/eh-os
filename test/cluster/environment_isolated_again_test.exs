defmodule Ehos.Cluster.EnvironmentIsolatedAgainTest do
  # D-148 (#923): Kubernetes 1.36 stops reading ehos-environment-isolated's parameters once the
  # policy is deleted and made again on a running API server, and refuses every pod in an
  # environment made afterwards, "no params found", until the API server restarts; 1.37 reads them
  # again. Here the policy and its binding are deleted and made again as the chart wrote them, and a
  # pod is asked for, with --dry-run=server, in an environment the operator makes afterwards.
  #
  # Not async: while the policy is gone, no environment's pods are held to their deny-by-default,
  # and a pod another test made then would be admitted unchecked.
  use Ehos.ClusterCase, async: false, tier: :cluster_full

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
    # isolation D-136 holds, as Helm applies them: server-side, as its field manager, so the next
    # `helm upgrade` still owns every field. On 1.36 that cannot mend the API server's cache, which
    # only a restart does, but `mix ehos.cluster deploy` refuses a cluster on 1.36 (D-148).
    on_exit(fn ->
      tmp =
        Path.join(System.tmp_dir!(), "ehos-isolated-again-#{System.unique_integer([:positive])}")

      File.mkdir_p!(tmp)
      # Each is tried, the binding even if the policy fails, and a failure is said after both.
      failed =
        for object <- [policy, binding], elem(apply_as_helm(object, tmp), 1) != 0, do: object

      File.rm_rf!(tmp)

      if failed != [],
        do: flunk("#{@isolated} could not be put back as the chart made it: #{inspect(failed)}")
    end)

    kubectl!(["delete", "validatingadmissionpolicybinding", @isolated, "--wait=true"])
    kubectl!(["delete", "validatingadmissionpolicy", @isolated, "--wait=true"])
    # The API server stops the parameters' cache a moment after the last policy reading them goes,
    # and a policy made again at once finds it still running. Nothing outside the API server shows
    # when it has stopped; 5 s reproduced #923 on k3s 1.36.4 every time it was tried.
    Process.sleep(5000)
    for object <- [policy, binding], do: {_output, 0} = apply_as_helm(object, dir)

    # The policy is in force again before anything is asked of it: an environment's namespace with
    # no deny-by-default is refused its pod. Until the admission plugin loads the policy, that pod
    # would be admitted, and so would the one the test is about, proving nothing.
    pod = pod()
    bare = bare_environment_namespace!(dir)

    await("#{@isolated} did not refuse a pod in #{bare} after it was made again", 30, fn ->
      create_as(replicaset_controller(), bare, pod, dir) == {:denied, @isolated}
    end)

    name = "cluster-test-isolated-#{System.unique_integer([:positive])}"
    managed = "ehos-env-" <> name
    kubectl!(["-n", namespace(), "apply", "-f", write!(environment(name), dir)])

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])
    end)

    await("#{managed}'s ehos-default-deny was not made", 60, fn ->
      match?({_output, 0}, kubectl(["-n", managed, "get", "networkpolicy", "ehos-default-deny"]))
    end)

    # The admission plugin sees the new deny-by-default a moment after it is written. On 1.36 the
    # policy never reads it, however long it is given.
    await(
      "a pod in #{managed} was still refused after #{@isolated} was made again",
      30,
      fn ->
        create_as(replicaset_controller(), managed, pod, dir) == :allowed
      end
    )
  end

  defp apply_as_helm(object, dir) do
    kubectl([
      "apply",
      "--server-side",
      "--field-manager=helm",
      "--force-conflicts",
      "-f",
      write!(object, dir)
    ])
  end

  # A namespace labelled as an environment's, which only the operator may make, with no network
  # rules of its own.
  defp bare_environment_namespace!(dir) do
    environment = "cluster-test-isolated-bare-#{System.unique_integer([:positive])}"
    name = "ehos-env-" <> environment

    manifest = %{
      "apiVersion" => "v1",
      "kind" => "Namespace",
      "metadata" => %{
        "name" => name,
        "labels" => %{
          "app.kubernetes.io/managed-by" => "ehos-operator",
          "ehos.empowered.house/environment" => environment,
          "pod-security.kubernetes.io/enforce" => "restricted",
          "pod-security.kubernetes.io/audit" => "restricted",
          "pod-security.kubernetes.io/warn" => "restricted"
        }
      }
    }

    kubectl!(["--as", service_account("operator"), "create", "-f", write!(manifest, dir)])
    on_exit(fn -> kubectl(["delete", "namespace", name, "--wait=false"]) end)
    name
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
