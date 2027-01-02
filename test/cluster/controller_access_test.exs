defmodule Ehos.Cluster.ControllerAccessTest do
  # D-117's Confirmation: who in the cluster may reach into EHOS's namespace, where the keys that
  # sign credentials are, and into the ingress controller's, whose pods the governance plane admits
  # by their labels and believes about each client (#778, #1493). Asked of the API server as each
  # service account, as operator_access_test.exs does, and as each user and group a binding names
  # (#1494). The ingress controller, which answers the internet, reads only ehos-ingress and
  # ehos-addresses (#846); only the controllers D-117 counts as the platform, and Kubernetes' and
  # k3s's own, have a way to run code in either namespace or to EHOS's secrets; and no `helm-`
  # account holds cluster-admin, as k3s's bundled Traefik's did.
  use Ehos.ClusterCase, async: true

  @moduletag evidence: "D-117"
  @moduletag timeout: :timer.minutes(5)

  @traefik "system:serviceaccount:ehos-ingress:traefik"
  @own ["ehos-ingress", "ehos-addresses"]

  # Who D-117 counts as the platform, by service account: cert-manager's controller and cainjector,
  # CloudNativePG's operator, and Kubernetes' own controllers, which keep what they make wherever
  # it is (the garbage collector, the namespace and quota controllers, those that make pods or the
  # objects that make them, and the one that aggregates roles). k3s's volume provisioner makes a pod
  # in a claim's namespace until #631. The Confirmation names the first of Kubernetes' controllers;
  # the rest make pods in every namespace by design (#846). Beside the service accounts, the users
  # k3s's own parts run as: the controller manager's, which reads Secrets and makes tokens for the
  # controllers above; the API server's, which reaches each kubelet; and k3s's cloud controller's,
  # whose ServiceLB makes a DaemonSet for a LoadBalancer Service in its namespace.
  @platform MapSet.new([
              "system:serviceaccount:cert-manager:cert-manager",
              "system:serviceaccount:cert-manager:cert-manager-cainjector",
              "system:serviceaccount:cnpg-system:cnpg-cloudnative-pg",
              "system:serviceaccount:kube-system:generic-garbage-collector",
              "system:serviceaccount:kube-system:namespace-controller",
              "system:serviceaccount:kube-system:resourcequota-controller",
              "system:serviceaccount:kube-system:clusterrole-aggregation-controller",
              "system:serviceaccount:kube-system:daemon-set-controller",
              "system:serviceaccount:kube-system:deployment-controller",
              "system:serviceaccount:kube-system:cronjob-controller",
              "system:serviceaccount:kube-system:job-controller",
              "system:serviceaccount:kube-system:replicaset-controller",
              "system:serviceaccount:kube-system:replication-controller",
              "system:serviceaccount:kube-system:statefulset-controller",
              "system:serviceaccount:kube-system:persistent-volume-binder",
              # D-148: Kubernetes 1.37's storage version migration, on by default: list and patch
              # on every resource, Secrets among them, no broader than the garbage collector.
              "system:serviceaccount:kube-system:storage-version-migrator-controller",
              "system:serviceaccount:kube-system:local-path-provisioner-service-account",
              "system:kube-controller-manager",
              "kube-apiserver",
              "k3s-cloud-controller-manager"
            ])

  # Each way to a secret in a namespace, or to a pod there: reading one; running code there,
  # directly or through an object that makes a pod or changes the template of one (a workload,
  # CloudNativePG's Cluster and Pooler), or in a pod already there; acting as one of its service
  # accounts; binding itself a role there; and changing the network rules there, which hold the
  # console's listeners to the ingress controller's pods.
  @ways [
    {"get", "secrets", []},
    {"list", "secrets", []},
    {"watch", "secrets", []},
    {"create", "pods", []},
    {"patch", "pods", []},
    {"update", "pods", []},
    {"create", "pods", [subresource: "exec"]},
    {"create", "pods", [subresource: "attach"]},
    {"create", "pods", [subresource: "portforward"]},
    {"patch", "pods", [subresource: "ephemeralcontainers"]},
    {"update", "pods", [subresource: "ephemeralcontainers"]},
    {"create", "deployments.apps", []},
    {"patch", "deployments.apps", []},
    {"update", "deployments.apps", []},
    {"create", "replicasets.apps", []},
    {"patch", "replicasets.apps", []},
    {"update", "replicasets.apps", []},
    {"create", "statefulsets.apps", []},
    {"patch", "statefulsets.apps", []},
    {"update", "statefulsets.apps", []},
    {"create", "daemonsets.apps", []},
    {"patch", "daemonsets.apps", []},
    {"update", "daemonsets.apps", []},
    {"create", "jobs.batch", []},
    {"create", "cronjobs.batch", []},
    {"patch", "cronjobs.batch", []},
    {"update", "cronjobs.batch", []},
    {"create", "clusters.postgresql.cnpg.io", []},
    {"patch", "clusters.postgresql.cnpg.io", []},
    {"update", "clusters.postgresql.cnpg.io", []},
    {"create", "poolers.postgresql.cnpg.io", []},
    {"patch", "poolers.postgresql.cnpg.io", []},
    {"update", "poolers.postgresql.cnpg.io", []},
    {"create", "serviceaccounts", [subresource: "token"]},
    {"impersonate", "serviceaccounts", []},
    {"impersonate", "users", []},
    {"impersonate", "groups", []},
    {"create", "rolebindings.rbac.authorization.k8s.io", []},
    {"patch", "rolebindings.rbac.authorization.k8s.io", []},
    {"update", "rolebindings.rbac.authorization.k8s.io", []},
    {"bind", "roles.rbac.authorization.k8s.io", []},
    {"bind", "clusterroles.rbac.authorization.k8s.io", []},
    {"escalate", "roles.rbac.authorization.k8s.io", []},
    {"escalate", "clusterroles.rbac.authorization.k8s.io", []},
    {"create", "networkpolicies.networking.k8s.io", []},
    {"patch", "networkpolicies.networking.k8s.io", []},
    {"update", "networkpolicies.networking.k8s.io", []},
    {"delete", "networkpolicies.networking.k8s.io", []},
    {"get", "nodes", [subresource: "proxy"]},
    {"create", "nodes", [subresource: "proxy"]}
  ]

  # Asked in EHOS's namespace alone, where the keys that sign credentials and the key that encrypts
  # the secrets of second factors are.
  @in_ehos_system [
    {"get", "secrets", [name: "ehos-governance-signing-keys"]},
    {"get", "secrets", [name: "ehos-governance-second-factor-key"]}
  ]

  # k3s's HelmChart installs its chart into the namespace it names, from a Job that runs as a
  # `helm-` account bound to cluster-admin: whoever may write one in any namespace may make a pod
  # in either. So it is asked in every namespace.
  @anywhere [
    {"create", "helmcharts.helm.cattle.io", []},
    {"patch", "helmcharts.helm.cattle.io", []},
    {"update", "helmcharts.helm.cattle.io", []}
  ]

  # EHOS's operator may create a RoleBinding in any namespace, of its own role, by its ClusterRole;
  # in a namespace it did not make the admission policy refuses it, which operator_access_test.exs
  # shows, and the API server's answer here is RBAC's alone.
  @held_by_admission [
    {"system:serviceaccount:ehos-system:ehos-operator",
     {"create", "rolebindings.rbac.authorization.k8s.io", []}}
  ]

  # The ingress controller reads the Secrets of its own namespace, where it runs.
  @its_own (for verb <- ["get", "list", "watch"] do
              {@traefik, "ehos-ingress", {verb, "secrets", []}}
            end)

  # Whoever holds system:masters is the installation administrator, whom D-117 does not limit.
  @administrators [{:group, "system:masters"}]

  setup_all do
    dir =
      Path.join(System.tmp_dir!(), "ehos-controller-access-#{System.unique_integer([:positive])}")

    File.mkdir_p!(dir)
    name = "cluster-test-#{System.unique_integer([:positive])}"

    kubectl!(["-n", namespace(), "apply", "-f", write!(environment(name), dir)])

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])
      File.rm_rf!(dir)
    end)

    env_namespace = "ehos-env-#{name}"

    await("#{env_namespace} was not made", 60, fn ->
      match?({_output, 0}, kubectl(["get", "namespace", env_namespace]))
    end)

    %{env_namespace: env_namespace, dir: dir}
  end

  # The API server's answer, yes or no; anything else fails the test, since a question left
  # unanswered would read as a refusal and hide a way in.
  defp answer!(user, verb, resource, namespace, opts \\ []) do
    subresource = for s <- List.wrap(opts[:subresource]), do: "--subresource=" <> s
    args = ["auth", "can-i", verb, resource, "--as", user, "-n", namespace | subresource]

    case kubectl(args) |> elem(0) |> String.split("\n", trim: true) |> List.last() do
      "yes" -> true
      "no" -> false
      other -> flunk("kubectl #{Enum.join(args, " ")} answered #{inspect(other)}")
    end
  end

  # Each question asked at once, a few at a time: one kubectl each.
  defp all_true(questions) do
    questions
    |> Task.async_stream(fn {key, ask} -> {key, ask.()} end,
      max_concurrency: 16,
      timeout: :infinity
    )
    |> Enum.flat_map(fn {:ok, {key, yes?}} -> if(yes?, do: [key], else: []) end)
  end

  defp items(kind) do
    kubectl!(["get", kind, "--all-namespaces", "-o", "json"])
    |> Jason.decode!()
    |> Map.fetch!("items")
  end

  describe "the ingress controller" do
    test "reads no Secret in any namespace but its two" do
      namespaces =
        for ns <- items("namespaces"), name = ns["metadata"]["name"], name not in @own, do: name

      # A listing that came back empty would make every refusal pass.
      assert namespace() in namespaces and "kube-system" in namespaces

      reading =
        all_true(
          for ns <- namespaces,
              verb <- ["get", "list", "watch"],
              do: {{verb, ns}, fn -> answer!(@traefik, verb, "secrets", ns) end}
        )

      assert reading == [], "Traefik may read Secrets in: #{inspect(reading)}"

      # It reads the addresses' certificates, where it serves them.
      assert can_i?(@traefik, "list", "secrets", "ehos-addresses")
    end

    test "reads no namespace's routes but its two, and nothing cluster-wide", %{
      env_namespace: env_namespace
    } do
      for ns <- [namespace(), env_namespace, "default"] do
        refute can_i?(@traefik, "list", "ingresses", ns)
        refute can_i?(@traefik, "list", "services", ns)
        refute can_i?(@traefik, "list", "ingressroutes.traefik.io", ns)
      end

      refute can_i?(@traefik, "list", "ingressclasses", "default")
      refute can_i?(@traefik, "list", "nodes", "default")

      assert can_i?(@traefik, "list", "ingresses", "ehos-addresses")
      assert can_i?(@traefik, "list", "ingressroutes.traefik.io", "ehos-ingress")
    end
  end

  describe "in ehos-system and ehos-ingress" do
    test "no service account, user or group but the platform's has a way to their pods or secrets",
         %{dir: dir} do
      subjects = subjects()
      namespaces = for ns <- items("namespaces"), do: ns["metadata"]["name"]

      assert {:user, @traefik} in subjects
      assert {:group, "system:authenticated"} in subjects
      assert namespace() in namespaces and "ehos-ingress" in namespaces

      reaching =
        subjects
        |> Task.async_stream(&{&1, ways_in(&1, namespaces, dir)},
          max_concurrency: 16,
          timeout: :infinity
        )
        |> Enum.flat_map(fn {:ok, {subject, ways}} -> Enum.map(ways, &{name(subject), &1}) end)

      # The questions are answered: CloudNativePG's operator holds most of these ways, in both.
      cnpg = "system:serviceaccount:cnpg-system:cnpg-cloudnative-pg"
      assert {cnpg, {namespace(), {"create", "pods", []}}} in reaching
      assert {cnpg, {"ehos-ingress", {"create", "pods", []}}} in reaching

      beyond =
        for {who, _way} = reach <- reaching, who not in @platform, do: reach

      assert beyond == [], "beyond the platform: #{inspect(beyond)}"
    end
  end

  # Every service account, and every user, group and service account a binding names, whether that
  # account exists yet or not, the administrators aside.
  defp subjects do
    accounts =
      for sa <- items("serviceaccounts"),
          do: service_account(sa["metadata"]["namespace"], sa["metadata"]["name"])

    bound =
      for binding <- items("clusterrolebindings") ++ items("rolebindings"),
          subject <- binding["subjects"] || [],
          do: bound_subject(subject, binding["metadata"]["namespace"])

    Enum.uniq(accounts ++ bound) -- @administrators
  end

  # A RoleBinding may leave a ServiceAccount's namespace out, and then means its own.
  defp bound_subject(%{"kind" => "User", "name" => name}, _namespace), do: {:user, name}
  defp bound_subject(%{"kind" => "Group", "name" => name}, _namespace), do: {:group, name}

  defp bound_subject(%{"kind" => "ServiceAccount", "name" => name} = subject, namespace),
    do: service_account(subject["namespace"] || namespace, name)

  defp service_account(namespace, name), do: {:user, "system:serviceaccount:#{namespace}:#{name}"}

  # The ways `subject` holds, as {namespace, way}, from one kubectl: @ways in EHOS's namespace and
  # the ingress controller's, @in_ehos_system in EHOS's, and @anywhere in each of `namespaces`. A
  # group is asked alone, for a user that holds nothing of its own.
  defp ways_in(subject, namespaces, dir) do
    asked =
      for(namespace <- [namespace(), "ehos-ingress"], way <- @ways, do: {namespace, way}) ++
        for(way <- @in_ehos_system, do: {namespace(), way}) ++
        for(namespace <- namespaces, way <- @anywhere, do: {namespace, way})

    checks =
      for {namespace, {verb, resource, opts} = way} <- asked,
          {name(subject), way} not in @held_by_admission,
          {name(subject), namespace, way} not in @its_own,
          do: {verb, resource, namespace, opts}

    for {{verb, resource, namespace, opts}, true} <- answers(subject, checks, dir),
        do: {namespace, {verb, resource, opts}}
  end

  defp answers({:user, name}, checks, dir), do: can_i_each(name, checks, dir)
  defp answers({:group, name}, checks, dir), do: group_can_i_each(name, checks, dir)

  defp name({:user, name}), do: name
  defp name({:group, name}), do: "group:" <> name

  test "no binding to cluster-admin names a helm- service account" do
    bindings = items("clusterrolebindings")
    assert bindings != []

    helm =
      for binding <- bindings,
          binding["roleRef"]["name"] == "cluster-admin",
          subject <- binding["subjects"] || [],
          subject["kind"] == "ServiceAccount",
          String.starts_with?(subject["name"], "helm-"),
          do: binding["metadata"]["name"]

    assert helm == []
  end
end
