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

    # The operator writes the rules one by one and says Ready once every one is in place
    # (`Ehos.Operator.EnvironmentController`): the first alone may be read with the others still
    # to come (#2498).
    Enum.find_value(1..60, fn attempt ->
      if attempt > 1, do: Process.sleep(1_000)
      match?(%{"status" => "True"}, ready(name))
    end) ||
      flunk("#{name} was not Ready within 60 s; its Ready condition: #{inspect(ready(name))}")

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

      deny =
        kubectl!(["-n", managed, "get", "networkpolicy", "ehos-default-deny", "-o", "json"])
        |> Jason.decode!()

      narrowed = put_in(deny, ["spec", "podSelector"], %{"matchLabels" => %{"a" => "b"}})
      egress_only = put_in(deny, ["spec", "policyTypes"], ["Egress"])

      assert apply_as(operator, managed, narrowed, dir) == {:denied, @policy}
      assert apply_as(operator, managed, egress_only, dir) == {:denied, @policy}
    end
  end

  # A namespace the operator makes and leaves without its deny-by-default, or makes again, runs
  # nothing: a pod there is refused until the rule is there.
  test "no pod runs in an environment namespace without its ehos-default-deny", %{
    operator: operator,
    tmp_dir: dir
  } do
    name = "cluster-test-bare-#{System.unique_integer([:positive])}"
    bare = "ehos-env-#{name}"

    namespace = %{
      "apiVersion" => "v1",
      "kind" => "Namespace",
      "metadata" => %{
        "name" => bare,
        "labels" => %{
          "app.kubernetes.io/managed-by" => "ehos-operator",
          "ehos.empowered.house/environment" => name,
          "pod-security.kubernetes.io/enforce" => "restricted",
          "pod-security.kubernetes.io/audit" => "restricted",
          "pod-security.kubernetes.io/warn" => "restricted"
        }
      }
    }

    assert as(operator, ["create", "-f", write!(namespace, dir)]) == :allowed
    on_exit(fn -> kubectl(["--as", operator, "delete", "namespace", bare, "--wait=false"]) end)

    # EHOS's own image, by digest, which the image rule admits there.
    ehos_image =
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

    pod = %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{"name" => "bare"},
      "spec" => %{
        "securityContext" => %{
          "runAsNonRoot" => true,
          "runAsUser" => 65_534,
          "seccompProfile" => %{"type" => "RuntimeDefault"}
        },
        "containers" => [
          %{
            "name" => "bare",
            "image" => ehos_image,
            "securityContext" => %{
              "allowPrivilegeEscalation" => false,
              "capabilities" => %{"drop" => ["ALL"]}
            }
          }
        ]
      }
    }

    # Pods are made by the ReplicaSet and Job controllers, not the operator: made here as the
    # cluster's own user, whom only admission stands in front of.
    {output, status} =
      kubectl(["-n", bare, "create", "--dry-run=server", "-f", write!(pod, dir)])

    refute status == 0
    assert output =~ "ValidatingAdmissionPolicy 'ehos-environment-isolated'"
  end

  # The environment's Ready condition, nil while it has none.
  defp ready(name) do
    {output, _status} =
      kubectl([
        "-n",
        namespace(),
        "get",
        "ehosenvironment",
        name,
        "-o",
        ~S'jsonpath={.status.conditions[?(@.type=="Ready")]}'
      ])

    case Jason.decode(last_line(output)) do
      {:ok, condition} when is_map(condition) -> condition
      _none -> nil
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
