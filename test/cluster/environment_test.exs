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

    # D-172: the namespace is its object's, by the object's uid.
    object = get!(["-n", namespace(), "ehosenvironment", name])
    assert labels["ehos.empowered.house/environment-uid"] == object["metadata"]["uid"]
    # D-174: and its type, which lets the operator delete it on its own once its object is gone.
    assert labels["ehos.empowered.house/environment-type"] == "ephemeral"

    for mode <- ~w(enforce audit warn) do
      assert labels["pod-security.kubernetes.io/#{mode}"] == "restricted"
    end

    binding = get!(["-n", ns, "rolebinding", "ehos-operator"])
    assert binding["roleRef"]["name"] == "ehos-operator-namespace"
    assert [%{"name" => "ehos-operator", "namespace" => "ehos-system"}] = binding["subjects"]

    # D-98: an ephemeral environment that names none gets the chart's ephemeral quota.
    assert get!(["-n", ns, "resourcequota", "ehos-environment"])["spec"]["hard"]["pods"] == "6"
    assert get!(["-n", ns, "limitrange", "ehos-environment"])["spec"]["limits"] != []

    policies =
      for policy <- get!(["-n", ns, "networkpolicies"])["items"], do: policy["metadata"]["name"]

    assert Enum.sort(policies) ==
             ~w(ehos-admit-same-namespace-to-services ehos-allow-dns ehos-allow-ingress-controller ehos-allow-same-namespace ehos-allow-telemetry ehos-default-deny)

    assert get!(["-n", namespace(), "ehosenvironment", name])["metadata"]["finalizers"] ==
             ["ehos.empowered.house/environment"]
  end

  # D-98: the quota and limits the governance plane writes into an ephemeral environment's spec
  # are applied; one above the chart's ceiling is applied at the ceiling's values (D-143); and a
  # production environment's own is merged over the chart's.
  # Every key the chart's ephemeral quota names, which the governance plane writes; the ceiling's
  # others the operator fills in.
  @within %{
    "pods" => "9",
    "limits.memory" => "1Gi",
    "requests.cpu" => "1",
    "requests.memory" => "512Mi"
  }

  @tag :own_environment
  @tag evidence: "D-98"
  test "applies an environment's own quota, and clamps one above the ceiling",
       %{tmp_dir: dir} do
    within = "cluster-test-#{System.unique_integer([:positive])}"
    above = "cluster-test-#{System.unique_integer([:positive])}"

    limits = [
      %{
        "type" => "Container",
        "defaultRequest" => %{"cpu" => "100m", "memory" => "128Mi"},
        "default" => %{"memory" => "256Mi"},
        "max" => %{"memory" => "512Mi"}
      }
    ]

    for {name, quota} <- [
          {within, @within},
          {above, %{"pods" => "99"}}
        ] do
      manifest =
        name
        |> environment()
        |> put_in(["spec", "quota"], quota)
        |> put_in(["spec", "limits"], limits)

      kubectl!([
        "--as",
        service_account("governance"),
        "-n",
        namespace(),
        "apply",
        "-f",
        write!(manifest, dir)
      ])

      on_exit(fn ->
        kubectl(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])
      end)
    end

    await_ready(within)
    hard = get!(["-n", "ehos-env-#{within}", "resourcequota", "ehos-environment"])["spec"]["hard"]

    # #586: the disk is bounded by the ceiling's, which the spec leaves out, as the governance plane
    # writes it; and the limits, which name no ephemeral-storage, are given the chart's for it.
    assert hard ==
             Map.merge(@within, %{
               "requests.ephemeral-storage" => "2Gi",
               "limits.ephemeral-storage" => "20Gi"
             })

    assert get!(["-n", "ehos-env-#{within}", "limitrange", "ehos-environment"])["spec"]["limits"]
           |> hd()
           |> get_in(["default", "ephemeral-storage"]) == "1Gi"

    assert get!(["-n", "ehos-env-#{within}", "limitrange", "ehos-environment"])["spec"]["limits"]
           |> hd()
           |> get_in(["max", "memory"]) == "512Mi"

    # D-143 amends D-98: a spec above the ceiling is applied at the ceiling's values, and reported.
    clamped =
      await("#{above} was not clamped", 60, fn ->
        status = get!(["-n", namespace(), "ehosenvironment", above])["status"] || %{}
        Enum.find(status["conditions"] || [], &(&1["reason"] == "AboveCeiling"))
      end)

    assert clamped["message"] =~ "pods 99 is held to the ceiling's 20"
    await_ready(above)

    assert get!(["-n", "ehos-env-#{above}", "resourcequota", "ehos-environment"])["spec"]["hard"][
             "pods"
           ] == "20"

    # D-143: a production environment's own quota, merged over the chart's.
    production = "cluster-test-#{System.unique_integer([:positive])}"

    manifest =
      production
      |> environment()
      |> put_in(["spec"], %{"type" => "production", "quota" => %{"pods" => "7"}})

    kubectl!([
      "--as",
      service_account("governance"),
      "-n",
      namespace(),
      "apply",
      "-f",
      write!(manifest, dir)
    ])

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosenvironment", production, "--wait=false"])
    end)

    await_ready(production)

    hard =
      get!(["-n", "ehos-env-#{production}", "resourcequota", "ehos-environment"])["spec"]["hard"]

    assert hard["pods"] == "7"
    assert hard["requests.memory"] == "4Gi"
  end

  # D-98, D-101, #482: the operator drops a deployment's data only where its environment says it
  # is ephemeral, so the API server refuses an update that retypes a production environment as
  # one, even from the governance plane that writes them. Deleting it and making it again under
  # its name is another object, which the governance plane does only once the name is free.
  @tag :own_environment
  test "keeps the type it was made with: an update does not retype a production one ephemeral",
       %{tmp_dir: dir} do
    name = "cluster-test-#{System.unique_integer([:positive])}"
    production = name |> environment() |> put_in(["spec", "type"], "production")
    as_governance = ["--as", service_account("governance"), "-n", namespace()]

    kubectl!(as_governance ++ ["apply", "-f", write!(production, dir)])

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])
    end)

    retyped = put_in(production, ["spec", "type"], "ephemeral")

    assert {output, status} =
             kubectl(as_governance ++ ["apply", "--dry-run=server", "-f", write!(retyped, dir)])

    assert status != 0
    assert output =~ "An environment's type does not change."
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

  # #1058: removed while the operator is still making it, it had no finalizer to hold it, and its
  # namespace stayed. The object is deleted once setup has written it, by when the operator has
  # usually added its finalizer, so a run seldom meets that race: the controllers' unit tests
  # prove the race's case, and this shows end to end that the namespace goes either way.
  @tag evidence: "D-172"
  test "removed straight after it is written, leaves no namespace", %{
    name: name,
    env_namespace: ns
  } do
    kubectl!(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])

    await("#{name}'s namespace was left behind", 120, fn ->
      match?({_not_found, 1}, kubectl(["get", "namespace", ns, "-o", "name"])) and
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

    # Traefik's plain entrypoint: no rule of its own closes it, and an environment's rules admit
    # Traefik's TLS port alone. Not the governance plane, which admits Traefik alone (#778).
    # The release's own pods: probes elsewhere carry Traefik's name label.
    target = pod_ip!("ehos-ingress", "app.kubernetes.io/instance=traefik-ehos-ingress")

    assert probe(elsewhere, target, 8000, dir) =~ "reached"

    output = probe(ns, target, 8000, dir)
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

    assert output =~ "Created the ephemeral environment #{name}, expiring at "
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

    assert output =~ "Created the ephemeral environment #{name}, expiring at "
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
        {:ok, _removed} = Ehos.EnvironmentLifecycle.remove(Ehos.Accounts.Scope.release(), environment, environment.name)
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

  defp get!(args), do: kubectl!(["get" | args] ++ ["-o", "json"]) |> json()

  # kubectl merges its warnings into the output: the object is what follows them.
  defp json(output) do
    {start, _length} = :binary.match(output, "{")
    output |> binary_part(start, byte_size(output) - start) |> Jason.decode!()
  end
end
