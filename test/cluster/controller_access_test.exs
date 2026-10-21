defmodule Ehos.Cluster.ControllerAccessTest do
  # D-117's Confirmation: who in the cluster may reach into EHOS's namespace, where the keys that
  # sign credentials are, asked of the API server as each service account, as
  # operator_access_test.exs does. The ingress controller, which answers the internet, reads only
  # ehos-ingress and ehos-addresses (#846); beside EHOS's own, only the controllers D-117 counts as
  # the platform may list Secrets, make pods or run commands in ehos-system; and no `helm-` account
  # holds cluster-admin, as k3s's bundled Traefik's did.
  use Ehos.ClusterCase, async: true

  @moduletag evidence: "D-117"
  @moduletag timeout: :timer.minutes(5)

  @traefik "system:serviceaccount:ehos-ingress:traefik"

  # Who D-117 counts as the platform, by service account: cert-manager's controller and cainjector,
  # CloudNativePG's operator, and Kubernetes' own controllers, which keep what they make wherever
  # it is (the garbage collector, the namespace and quota controllers, the workload controllers
  # that make pods). k3s's volume provisioner makes a pod in a claim's namespace until #631.
  @platform MapSet.new([
              "system:serviceaccount:cert-manager:cert-manager",
              "system:serviceaccount:cert-manager:cert-manager-cainjector",
              "system:serviceaccount:cnpg-system:cnpg-cloudnative-pg",
              "system:serviceaccount:kube-system:generic-garbage-collector",
              "system:serviceaccount:kube-system:namespace-controller",
              "system:serviceaccount:kube-system:resourcequota-controller",
              "system:serviceaccount:kube-system:daemon-set-controller",
              "system:serviceaccount:kube-system:job-controller",
              "system:serviceaccount:kube-system:replicaset-controller",
              "system:serviceaccount:kube-system:replication-controller",
              "system:serviceaccount:kube-system:statefulset-controller",
              "system:serviceaccount:kube-system:persistent-volume-binder",
              "system:serviceaccount:kube-system:local-path-provisioner-service-account"
            ])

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

  describe "the ingress controller" do
    test "reads no Secret in ehos-system, an environment's namespace or kube-system", %{
      env_namespace: env_namespace
    } do
      for ns <- [namespace(), env_namespace, "kube-system"], verb <- ["get", "list", "watch"] do
        refute can_i?(@traefik, verb, "secrets", ns), "Traefik may #{verb} Secrets in #{ns}"
      end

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
    test "no service account but EHOS's own and the platform's lists Secrets, makes pods or runs commands" do
      accounts =
        kubectl!(["get", "serviceaccounts", "--all-namespaces", "-o", "json"])
        |> Jason.decode!()
        |> Map.fetch!("items")
        |> Enum.map(fn sa ->
          "system:serviceaccount:#{sa["metadata"]["namespace"]}:#{sa["metadata"]["name"]}"
        end)

      # A listing that came back empty would make every refusal pass.
      assert @traefik in accounts

      reaching =
        for account <- accounts,
            not String.starts_with?(account, "system:serviceaccount:#{namespace()}:"),
            {verb, resource, opts} <- [
              {"list", "secrets", []},
              {"create", "pods", []},
              {"create", "pods", [subresource: "exec"]}
            ],
            can_i?(account, verb, resource, namespace(), opts),
            uniq: true,
            do: account

      assert MapSet.subset?(MapSet.new(reaching), @platform),
             "beyond the platform: #{inspect(MapSet.difference(MapSet.new(reaching), @platform) |> MapSet.to_list())}"
    end
  end

  test "no binding to cluster-admin names a helm- service account" do
    bindings =
      kubectl!(["get", "clusterrolebindings", "-o", "json"])
      |> Jason.decode!()
      |> Map.fetch!("items")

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
