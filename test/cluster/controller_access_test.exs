defmodule Ehos.Cluster.ControllerAccessTest do
  # D-117's Confirmation: who in the cluster may reach into EHOS's namespace, where the keys that
  # sign credentials are, asked of the API server as each service account, as
  # operator_access_test.exs does. The ingress controller, which answers the internet, reads only
  # ehos-ingress and ehos-addresses (#846); only the controllers D-117 counts as the platform, and
  # Kubernetes' own, have a way to EHOS's secrets; and no `helm-` account holds cluster-admin, as
  # k3s's bundled Traefik's did.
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
  # the rest make pods in every namespace by design (#846).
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
              "system:serviceaccount:kube-system:local-path-provisioner-service-account"
            ])

  # Each way to a secret in ehos-system: reading one, the signing keys by their name among them;
  # running code there, directly or through an object that makes a pod, or in a pod already there;
  # acting as one of its service accounts; and binding itself a role there.
  @ways [
    {"get", "secrets", []},
    {"list", "secrets", []},
    {"watch", "secrets", []},
    {"get", "secrets/ehos-governance-signing-keys", []},
    {"create", "pods", []},
    {"patch", "pods", []},
    {"create", "pods", [subresource: "exec"]},
    {"create", "pods", [subresource: "attach"]},
    {"create", "pods", [subresource: "portforward"]},
    {"patch", "pods", [subresource: "ephemeralcontainers"]},
    {"update", "pods", [subresource: "ephemeralcontainers"]},
    {"create", "deployments.apps", []},
    {"patch", "deployments.apps", []},
    {"update", "deployments.apps", []},
    {"create", "replicasets.apps", []},
    {"create", "statefulsets.apps", []},
    {"create", "daemonsets.apps", []},
    {"create", "jobs.batch", []},
    {"create", "cronjobs.batch", []},
    {"create", "serviceaccounts", [subresource: "token"]},
    {"impersonate", "serviceaccounts", []},
    {"impersonate", "users", []},
    {"impersonate", "groups", []},
    {"create", "rolebindings.rbac.authorization.k8s.io", []},
    {"patch", "rolebindings.rbac.authorization.k8s.io", []},
    {"bind", "roles.rbac.authorization.k8s.io", []},
    {"bind", "clusterroles.rbac.authorization.k8s.io", []},
    {"escalate", "clusterroles.rbac.authorization.k8s.io", []},
    {"get", "nodes", [subresource: "proxy"]},
    {"create", "nodes", [subresource: "proxy"]}
  ]

  # EHOS's operator may create a RoleBinding in any namespace, of its own role, by its ClusterRole;
  # in ehos-system the admission policy refuses it, which operator_access_test.exs shows, and the
  # API server's answer here is RBAC's alone.
  @held_by_admission [
    {"system:serviceaccount:ehos-system:ehos-operator",
     {"create", "rolebindings.rbac.authorization.k8s.io", []}}
  ]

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

    %{env_namespace: env_namespace}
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

  describe "in ehos-system" do
    test "no service account but the platform's has a way to its secrets" do
      accounts =
        for sa <- items("serviceaccounts"),
            do: "system:serviceaccount:#{sa["metadata"]["namespace"]}:#{sa["metadata"]["name"]}"

      assert @traefik in accounts

      reaching =
        all_true(
          for account <- accounts,
              {verb, resource, opts} = way <- @ways,
              {account, way} not in @held_by_admission,
              do: {account, fn -> answer!(account, verb, resource, namespace(), opts) end}
        )
        |> MapSet.new()

      # The questions are answered: CloudNativePG's operator holds most of these ways.
      assert "system:serviceaccount:cnpg-system:cnpg-cloudnative-pg" in reaching

      beyond = MapSet.difference(reaching, @platform) |> Enum.sort()
      assert beyond == [], "beyond the platform: #{inspect(beyond)}"
    end
  end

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
