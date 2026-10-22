defmodule Ehos.Cluster.EnvironmentNetworkTest do
  # D-136 (#912): the network rules the operator writes in an environment admit, out, only the peers
  # EHOS names, and its deny-by-default stays, so nothing it makes there reaches outside the
  # installation. Each request is made as its service account, with --dry-run=server, so the API
  # server admits it in full and nothing is written; each refusal names the policy that refuses it.
  use Ehos.ClusterCase, async: true

  @moduletag :tmp_dir
  @moduletag evidence: "D-136"

  @policy "ehos-environment-network"

  setup_all do
    name = "cluster-test-#{System.unique_integer([:positive])}"
    managed = "ehos-env-#{name}"

    dir =
      Path.join(
        System.tmp_dir!(),
        "ehos-environment-network-#{System.unique_integer([:positive])}"
      )

    kubectl!(["-n", namespace(), "apply", "-f", write!(environment(name), dir)])

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])
      File.rm_rf!(dir)
    end)

    await("#{managed}'s ehos-default-deny was not made", 60, fn ->
      match?({_output, 0}, kubectl(["-n", managed, "get", "networkpolicy", "ehos-default-deny"]))
    end)

    %{managed: managed, operator: service_account("operator")}
  end

  test "every rule the operator made in an environment is one it may write again", %{
    managed: managed,
    operator: operator,
    tmp_dir: dir
  } do
    policies =
      kubectl!(["-n", managed, "get", "networkpolicy", "-o", "json"])
      |> Jason.decode!()
      |> Map.fetch!("items")

    assert Enum.map(policies, & &1["metadata"]["name"]) |> Enum.member?("ehos-allow-dns")

    for policy <- policies do
      assert apply_as(operator, managed, policy, dir) == :allowed, policy["metadata"]["name"]
    end
  end

  test "a binding's rule to a data resource's instances is allowed", %{
    managed: managed,
    operator: operator,
    tmp_dir: dir
  } do
    peer = %{
      "namespaceSelector" => %{"matchLabels" => %{"kubernetes.io/metadata.name" => "ehos-data"}},
      "podSelector" => %{
        "matchLabels" => %{"cnpg.io/cluster" => "shared-1", "cnpg.io/podRole" => "instance"}
      }
    }

    assert create_as(operator, managed, egress("ehos-data-office", [peer]), dir) == :allowed
  end

  describe "refused" do
    test "an address block, a rule with no peer, or a selector that names every namespace", %{
      managed: managed,
      operator: operator,
      tmp_dir: dir
    } do
      for peers <- [
            [%{"ipBlock" => %{"cidr" => "0.0.0.0/0"}}],
            nil,
            [%{"namespaceSelector" => %{}, "podSelector" => %{}}],
            [%{"namespaceSelector" => %{}}]
          ] do
        assert create_as(operator, managed, egress("ehos-out", peers), dir) == {:denied, @policy},
               inspect(peers)
      end
    end

    test "a namespace, or pods in a named one, the list does not name", %{
      managed: managed,
      operator: operator,
      tmp_dir: dir
    } do
      in_namespace = fn ns, labels ->
        %{
          "namespaceSelector" => %{"matchLabels" => %{"kubernetes.io/metadata.name" => ns}},
          "podSelector" => %{"matchLabels" => labels}
        }
      end

      for peer <- [
            in_namespace.("default", %{}),
            in_namespace.("kube-system", %{}),
            in_namespace.(namespace(), %{"app.kubernetes.io/component" => "egress-proxy"}),
            in_namespace.("ehos-data", %{"cnpg.io/podRole" => "instance"}),
            %{
              "namespaceSelector" => %{
                "matchExpressions" => [
                  %{"key" => "kubernetes.io/metadata.name", "operator" => "Exists"}
                ]
              },
              "podSelector" => %{}
            }
          ] do
        assert create_as(operator, managed, egress("ehos-out", [peer]), dir) == {:denied, @policy},
               inspect(peer)
      end
    end

    test "deleting the deny-by-default, or changing it", %{
      managed: managed,
      operator: operator,
      tmp_dir: dir
    } do
      assert as(operator, [
               "-n",
               managed,
               "delete",
               "networkpolicy",
               "ehos-default-deny",
               "--dry-run=server"
             ]) == {:denied, @policy}

      changed =
        put_in(
          egress("ehos-default-deny", [%{"podSelector" => %{}}]),
          ["spec", "podSelector"],
          %{}
        )

      assert apply_as(operator, managed, changed, dir) == {:denied, @policy}
    end
  end

  # A rule selecting every pod, admitting out only to `peers`; nil for a rule with no peer at all.
  defp egress(name, peers) do
    rule = if peers, do: %{"to" => peers}, else: %{}

    %{
      "apiVersion" => "networking.k8s.io/v1",
      "kind" => "NetworkPolicy",
      "metadata" => %{"name" => name},
      "spec" => %{
        "podSelector" => %{},
        "policyTypes" => ["Egress"],
        "egress" => [rule]
      }
    }
  end

  # An apply, an update of what is there, as `user`, its server-set fields dropped.
  defp apply_as(user, ns, object, dir) do
    object =
      update_in(object, ["metadata"], &Map.take(&1, ["name", "labels", "annotations"]))
      |> Map.delete("status")

    as(user, [
      "-n",
      ns,
      "apply",
      "--server-side",
      "--force-conflicts",
      "--field-manager",
      "ehos-operator",
      "--dry-run=server",
      "-f",
      write!(object, dir)
    ])
  end
end
