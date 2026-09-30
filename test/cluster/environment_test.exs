defmodule Ehos.Cluster.EnvironmentTest do
  # D-55 and D-58: an EhosEnvironment the governance plane writes is realised by the operator as a
  # restricted namespace with its binding, quota, limits and network rules, and removed with it.
  use Ehos.ClusterCase, async: true

  @moduletag :tmp_dir
  @moduletag evidence: "D-55"
  # A test waits up to a minute for Ready and a minute and a half for a namespace to go, and a
  # loaded cluster uses them: ExUnit's own minute would end it first.
  @moduletag timeout: :timer.minutes(5)

  # Every test but those that make their own gets an environment written as the console writes one.
  setup %{tmp_dir: dir} = context do
    if context[:own_environment], do: {:ok, %{}}, else: {:ok, written_environment(dir)}
  end

  defp written_environment(dir) do
    name = "cluster-test-#{System.unique_integer([:positive])}"

    # Written as the governance plane's own account, which is how the console writes it.
    kubectl!([
      "--as",
      service_account("governance"),
      "-n",
      namespace(),
      "apply",
      "-f",
      write!(environment(name), dir)
    ])

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])
    end)

    %{name: name, env_namespace: "ehos-env-#{name}"}
  end

  test "is realised as its namespace, restricted, with its binding, quota, limits and network rules",
       %{name: name, env_namespace: ns} do
    ready = await_ready(name)

    assert ready["status"] == "True"
    assert ready["reason"] == "Realised"

    labels = get!(["namespace", ns])["metadata"]["labels"]

    assert labels["app.kubernetes.io/managed-by"] == "ehos-operator"
    assert labels["ehos.empowered.house/environment"] == name

    for mode <- ~w(enforce audit warn) do
      assert labels["pod-security.kubernetes.io/#{mode}"] == "restricted"
    end

    binding = get!(["-n", ns, "rolebinding", "ehos-operator"])
    assert binding["roleRef"]["name"] == "ehos-operator-namespace"
    assert [%{"name" => "ehos-operator", "namespace" => "ehos-system"}] = binding["subjects"]

    assert get!(["-n", ns, "resourcequota", "ehos-environment"])["spec"]["hard"]["pods"] == "20"
    assert get!(["-n", ns, "limitrange", "ehos-environment"])["spec"]["limits"] != []

    policies =
      for policy <- get!(["-n", ns, "networkpolicies"])["items"], do: policy["metadata"]["name"]

    assert Enum.sort(policies) ==
             ~w(ehos-allow-dns ehos-allow-ingress-controller ehos-allow-same-namespace ehos-default-deny)

    assert get!(["-n", namespace(), "ehosenvironment", name])["metadata"]["finalizers"] ==
             ["ehos.empowered.house/environment"]
  end

  @tag evidence: "D-58"
  test "deleted, keeps its finalizer until its namespace is gone, then goes", %{
    name: name,
    env_namespace: ns
  } do
    await_ready(name)

    kubectl!(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])

    # The namespace goes first: while it exists, the object is held.
    await("#{name}'s namespace was not deleted", 90, fn ->
      case kubectl(["get", "namespace", ns, "-o", "name"]) do
        {_output, 0} ->
          assert {_object, 0} = kubectl(["-n", namespace(), "get", "ehosenvironment", name])
          false

        {_not_found, _status} ->
          true
      end
    end)

    await("#{name} was not let go", 60, fn ->
      match?({_not_found, 1}, kubectl(["-n", namespace(), "get", "ehosenvironment", name]))
    end)
  end

  test "a pod in it resolves names, and reaches no pod in another namespace", %{
    name: name,
    env_namespace: ns,
    tmp_dir: dir
  } do
    await_ready(name)

    # The positive control: the same probe, from a namespace with no network rules.
    elsewhere = "cluster-test-probe-#{System.unique_integer([:positive])}"
    kubectl!(["create", "namespace", elsewhere])
    on_exit(fn -> kubectl(["delete", "namespace", elsewhere, "--wait=false"]) end)

    target =
      kubectl!([
        "-n",
        namespace(),
        "get",
        "pods",
        "-l",
        "app.kubernetes.io/component=governance",
        "-o",
        "jsonpath={.items[0].status.podIP}"
      ])
      |> last_line()

    assert probe(elsewhere, target, dir) =~ "reached"

    output = probe(ns, target, dir)
    assert output =~ "dns-ok"
    assert output =~ "blocked"
  end

  # D-58: the installer's way to the first environment writes its object as the console does. The
  # release command starts nothing, so it must start the Kubernetes client itself.
  @tag evidence: "D-58"
  @tag :own_environment
  test "the release command creates an environment the operator realises, and it is removed" do
    name = "cluster-test-release-#{System.unique_integer([:positive])}"

    output =
      release!(~s[Ehos.Release.create_environment("#{name}", "ephemeral")])

    assert output =~ "Created the ephemeral environment #{name}."
    assert await_ready(name)["status"] == "True"

    remove!(name)
  end

  # Stage 4's closing test creates `staging` so, from a script that starts nothing but the
  # database: on a fresh cluster, where it did not exist yet, that failed with cluster_refused.
  @tag evidence: "D-58"
  @tag :own_environment
  test "creating an environment from a script that starts nothing writes its object" do
    name = "cluster-test-script-#{System.unique_integer([:positive])}"

    output =
      release!("""
      {:ok, _started} = Application.ensure_all_started(:ssl)
      :ok = Application.ensure_loaded(:ehos)

      {:ok, :ok, _apps} =
        Ecto.Migrator.with_repo(Ehos.Repo, fn _repo ->
          Ehos.Release.print_environment("#{name}", "ephemeral")
        end)
      """)

    assert output =~ "Created the ephemeral environment #{name}."
    assert await_ready(name)["status"] == "True"

    remove!(name)
  end

  # Removes the environment as the release scope, as the console removes one, and waits until the
  # cluster has let its object go, so the tests leave no current row behind.
  defp remove!(name) do
    release!("""
    {:ok, _result, _apps} =
      Ecto.Migrator.with_repo(Ehos.Repo, fn _repo ->
        environment = Ehos.Environments.get_environment_by_name("#{name}")
        {:ok, _removed} = Ehos.Environments.remove(Ehos.Accounts.Scope.release(), environment)
      end)
    """)

    await("#{name} was not removed from the cluster", 90, fn ->
      match?({_not_found, 1}, kubectl(["-n", namespace(), "get", "ehosenvironment", name]))
    end)
  end

  # Runs `code` with the release's `eval` in the governance plane's server container, which holds
  # the token the command writes with.
  defp release!(code) do
    kubectl!([
      "-n",
      namespace(),
      "exec",
      "deploy/ehos-governance",
      "--container",
      "governance",
      "--",
      "/app/bin/ehos",
      "eval",
      code
    ])
  end

  defp await_ready(name) do
    await("#{name} was not Ready", 60, fn ->
      status = get!(["-n", namespace(), "ehosenvironment", name])["status"] || %{}

      Enum.find(status["conditions"] || [], &(&1["type"] == "Ready" and &1["status"] == "True"))
    end)
  end

  # Runs EHOS's own image, by digest, restricted, in `ns`: it resolves the API server's name and
  # tries the governance pod's port 4000 directly, then prints what happened.
  #
  # kube-router programs a new pod's rules a moment after the pod starts, and a connection in that
  # moment gets through: measured on k3s 1.36.4, the first attempt, at once, did; every one from
  # two seconds on was refused. The probe waits five seconds, so it tests the rules, not the race.
  defp probe(ns, target, dir) do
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

    pod = "probe-#{System.unique_integer([:positive])}"

    script = """
    sleep 5
    getent hosts kubernetes.default.svc.cluster.local > /dev/null && echo dns-ok
    if timeout 3 bash -c '< /dev/tcp/#{target}/4000'; then echo reached; else echo blocked; fi
    """

    manifest = %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{"name" => pod},
      "spec" => %{
        "restartPolicy" => "Never",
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
            "command" => ["bash", "-c", script],
            "securityContext" => %{
              "allowPrivilegeEscalation" => false,
              "capabilities" => %{"drop" => ["ALL"]}
            }
          }
        ]
      }
    }

    path = write!(manifest, dir)

    # A new namespace's default service account appears a moment after it.
    await("the probe could not be created in #{ns}", 20, fn ->
      match?({_output, 0}, kubectl(["-n", ns, "create", "-f", path]))
    end)

    await("the probe in #{ns} did not finish", 60, fn ->
      get!(["-n", ns, "pod", pod])["status"]["phase"] in ["Succeeded", "Failed"]
    end)

    kubectl!(["-n", ns, "logs", pod])
  end

  defp get!(args), do: kubectl!(["get" | args] ++ ["-o", "json"]) |> json()

  # kubectl merges its warnings into the output: the object is what follows them.
  defp json(output) do
    {start, _length} = :binary.match(output, "{")
    output |> binary_part(start, byte_size(output) - start) |> Jason.decode!()
  end

  defp last_line(output), do: output |> String.split("\n", trim: true) |> List.last()
end
