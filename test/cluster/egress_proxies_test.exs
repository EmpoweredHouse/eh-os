defmodule Ehos.Cluster.EgressProxiesTest do
  # D-135 (#918): what may be written in ehos-egress, the namespace of the applications' egress
  # proxies, and which proxy an environment's rule may name. Each request is made as its service
  # account, with --dry-run=server, so the API server admits it in full and nothing is written;
  # each refusal names the policy that refuses it.
  use Ehos.ClusterCase, async: true

  @moduletag :tmp_dir
  @moduletag evidence: "D-135"

  @egress "ehos-egress"
  @writes "ehos-operator-writes"
  @writers "ehos-egress-proxies-writers"
  @network "ehos-environment-network"

  setup_all do
    name = "cluster-test-#{System.unique_integer([:positive])}"
    managed = "ehos-env-#{name}"

    dir =
      Path.join(System.tmp_dir!(), "ehos-egress-proxies-#{System.unique_integer([:positive])}")

    kubectl!(["-n", namespace(), "apply", "-f", write!(environment(name), dir)])

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])
      File.rm_rf!(dir)
    end)

    await("#{managed}'s ehos-default-deny was not made", 60, fn ->
      match?({_output, 0}, kubectl(["-n", managed, "get", "networkpolicy", "ehos-default-deny"]))
    end)

    %{environment: name, managed: managed, operator: service_account("operator")}
  end

  test "ehos-egress is the chart's, restricted, and denies every pod both ways" do
    labels =
      kubectl!(["get", "namespace", @egress, "-o", "jsonpath={.metadata.labels}"])
      |> last_line()
      |> Jason.decode!()

    assert labels["pod-security.kubernetes.io/enforce"] == "restricted"
    refute labels["app.kubernetes.io/managed-by"] == "ehos-operator"

    deny =
      kubectl!(["-n", @egress, "get", "networkpolicy", "ehos-default-deny", "-o", "json"])
      |> Jason.decode!()

    assert deny["spec"]["podSelector"] == %{}
    assert Enum.sort(deny["spec"]["policyTypes"]) == ["Egress", "Ingress"]
  end

  describe "the operator, in ehos-egress" do
    test "writes a proxy's labelled objects, its rule, and the pull credential's copy", %{
      environment: environment,
      operator: operator,
      tmp_dir: dir
    } do
      for object <- [
            configmap(environment, "office"),
            service(environment, "office"),
            rule(environment, "office"),
            pull_secret()
          ] do
        # Applied, not created: on an installation with a pull credential, the operator has
        # written ehos-pull there already.
        assert apply_as(operator, @egress, object, dir) == :allowed, object["kind"]
      end
    end

    test "a proxy's Deployment runs EHOS's image, labels its pods as that proxy alone, and mounts no token, projected or not",
         %{environment: environment, operator: operator, tmp_dir: dir} do
      image = ehos_image()
      good = deployment(environment, "office", image)

      assert create_as(operator, @egress, good, dir) == :allowed

      for bad <- [
            put_image(good, "ghcr.io/empoweredhouse/other@sha256:" <> String.duplicate("b", 64)),
            good
            |> put_in(
              ["spec", "template", "metadata", "labels"],
              proxy_labels(environment, "billing")
            )
            |> put_in(["spec", "selector", "matchLabels"], proxy_labels(environment, "billing")),
            put_in(good, ["spec", "template", "spec", "automountServiceAccountToken"], true),
            good
            |> put_in(["spec", "template", "spec", "volumes"], [
              %{
                "name" => "token",
                "projected" => %{
                  "sources" => [%{"serviceAccountToken" => %{"path" => "token"}}]
                }
              }
            ])
          ] do
        assert create_as(operator, @egress, bad, dir) == {:denied, @writes}
      end
    end

    test "a rule that leaves egress to the deny-by-default, or a pull credential of another type",
         %{
           environment: environment,
           operator: operator,
           tmp_dir: dir
         } do
      ingress_only = put_in(rule(environment, "office"), ["spec", "policyTypes"], ["Ingress"])
      token = Map.merge(pull_secret(), %{"type" => "Opaque"})

      assert create_as(operator, @egress, ingress_only, dir) == {:denied, @writes}
      assert create_as(operator, @egress, token, dir) == {:denied, @writes}
    end

    test "writes nothing unlabelled, no other Secret, and no pod", %{
      environment: environment,
      operator: operator,
      tmp_dir: dir
    } do
      unlabelled =
        update_in(configmap(environment, "office"), ["metadata"], &Map.delete(&1, "labels"))

      secret = put_in(pull_secret(), ["metadata", "name"], "other")

      assert create_as(operator, @egress, unlabelled, dir) == {:denied, @writes}
      assert create_as(operator, @egress, secret, dir) == {:denied, @writes}

      # Its Role there gives it no pod: the ReplicaSet controller makes each proxy's.
      {answer, _status} =
        kubectl(["--as", operator, "-n", @egress, "auth", "can-i", "create", "pods"])

      assert last_line(answer) == "no"
    end

    test "a proxy's rule reaches only DNS and public addresses, and admits only its own workload",
         %{environment: environment, operator: operator, tmp_dir: dir} do
      inside =
        put_in(rule(environment, "office"), ["spec", "egress"], [
          %{"to" => [%{"ipBlock" => %{"cidr" => "10.0.0.0/8"}}]}
        ])

      everywhere =
        put_in(rule(environment, "office"), ["spec", "egress"], [
          %{"to" => [%{"ipBlock" => %{"cidr" => "0.0.0.0/0"}}]}
        ])

      another_application =
        put_in(rule(environment, "office"), ["spec", "ingress"], [
          %{"from" => [workload_peer(environment, "billing")]}
        ])

      another_proxy =
        put_in(
          rule(environment, "office"),
          ["spec", "podSelector", "matchLabels"],
          proxy_labels(environment, "billing")
        )

      for object <- [inside, everywhere, another_application, another_proxy] do
        assert create_as(operator, @egress, object, dir) == {:denied, @writes},
               inspect(object["spec"])
      end
    end
  end

  # CloudNativePG's operator may write Services and pods anywhere, so only this policy keeps it out.
  describe "the operator, changing what is there" do
    test "never takes the chart's deny-by-default for a proxy's rule, nor deletes it", %{
      environment: environment,
      operator: operator,
      tmp_dir: dir
    } do
      taken =
        put_in(rule(environment, "office"), ["metadata", "name"], "ehos-default-deny")

      assert apply_as(operator, @egress, taken, dir) == {:denied, @writes}

      assert as(operator, [
               "-n",
               @egress,
               "delete",
               "networkpolicy",
               "ehos-default-deny",
               "--dry-run=server"
             ]) == {:denied, @writes}
    end
  end

  test "no other service account writes in ehos-egress", %{environment: environment, tmp_dir: dir} do
    assert create_as(
             "system:serviceaccount:cnpg-system:cnpg-cloudnative-pg",
             @egress,
             service(environment, "office"),
             dir
           ) == {:denied, @writers}
  end

  describe "an environment's rule" do
    test "names the selected application's own proxy there", %{
      environment: environment,
      managed: managed,
      operator: operator,
      tmp_dir: dir
    } do
      assert create_as(operator, managed, to_proxy(environment, "office", "office"), dir) ==
               :allowed
    end

    test "names no other application's proxy, nor one of another environment", %{
      environment: environment,
      managed: managed,
      operator: operator,
      tmp_dir: dir
    } do
      assert create_as(operator, managed, to_proxy(environment, "office", "billing"), dir) ==
               {:denied, @network}

      assert create_as(operator, managed, to_proxy("production", "office", "office"), dir) ==
               {:denied, @network}
    end
  end

  defp proxy_labels(environment, application) do
    %{
      "app.kubernetes.io/component" => "egress-proxy",
      "ehos.empowered.house/application" => application,
      "ehos.empowered.house/environment" => environment
    }
  end

  defp labelled(kind, api_version, name, environment, application, spec) do
    %{
      "apiVersion" => api_version,
      "kind" => kind,
      "metadata" => %{
        "name" => name,
        "labels" =>
          Map.put(
            proxy_labels(environment, application),
            "app.kubernetes.io/managed-by",
            "ehos-operator"
          )
      }
    }
    |> Map.merge(spec)
  end

  defp configmap(environment, application),
    do:
      labelled("ConfigMap", "v1", "proxy-#{application}", environment, application, %{
        "data" => %{"squid.conf" => "http_port 3128\n"}
      })

  defp service(environment, application),
    do:
      labelled("Service", "v1", "proxy-#{application}", environment, application, %{
        "spec" => %{
          "selector" => proxy_labels(environment, application),
          "ports" => [%{"name" => "proxy", "port" => 3128}]
        }
      })

  defp workload_peer(environment, application) do
    %{
      "namespaceSelector" => %{
        "matchLabels" => %{"kubernetes.io/metadata.name" => "ehos-env-#{environment}"}
      },
      "podSelector" => %{
        "matchLabels" => %{
          "ehos.empowered.house/application" => application,
          "app.kubernetes.io/component" => "workload"
        }
      }
    }
  end

  defp rule(environment, application) do
    dns = %{
      "namespaceSelector" => %{"matchLabels" => %{"kubernetes.io/metadata.name" => "kube-system"}},
      "podSelector" => %{"matchLabels" => %{"k8s-app" => "kube-dns"}}
    }

    public = %{
      "ipBlock" => %{
        "cidr" => "0.0.0.0/0",
        "except" => ~w(0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12
             192.0.0.0/24 192.0.2.0/24 192.168.0.0/16 198.18.0.0/15 198.51.100.0/24
             203.0.113.0/24 224.0.0.0/3)
      }
    }

    labelled(
      "NetworkPolicy",
      "networking.k8s.io/v1",
      "proxy-#{application}",
      environment,
      application,
      %{
        "spec" => %{
          "podSelector" => %{"matchLabels" => proxy_labels(environment, application)},
          "policyTypes" => ["Ingress", "Egress"],
          "ingress" => [
            %{"from" => [workload_peer(environment, application)], "ports" => [%{"port" => 3128}]}
          ],
          "egress" => [%{"to" => [dns]}, %{"to" => [public], "ports" => [%{"port" => 443}]}]
        }
      }
    )
  end

  # The workload's rule in its environment, out to the proxy of `proxy_application` in `environment`.
  defp to_proxy(environment, application, proxy_application) do
    %{
      "apiVersion" => "networking.k8s.io/v1",
      "kind" => "NetworkPolicy",
      "metadata" => %{"name" => "ehos-egress-#{application}"},
      "spec" => %{
        "podSelector" => %{
          "matchLabels" => %{
            "ehos.empowered.house/application" => application,
            "app.kubernetes.io/component" => "workload"
          }
        },
        "policyTypes" => ["Egress"],
        "egress" => [
          %{
            "to" => [
              %{
                "namespaceSelector" => %{
                  "matchLabels" => %{"kubernetes.io/metadata.name" => @egress}
                },
                "podSelector" => %{"matchLabels" => proxy_labels(environment, proxy_application)}
              }
            ],
            "ports" => [%{"port" => 3128}]
          }
        ]
      }
    }
  end

  defp ehos_image do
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
  end

  defp put_image(deployment, image),
    do:
      put_in(deployment, ["spec", "template", "spec", "containers", Access.at(0), "image"], image)

  # A proxy's Deployment as the operator is to write it, under pod security `restricted`.
  defp deployment(environment, application, image) do
    labels = proxy_labels(environment, application)

    labelled("Deployment", "apps/v1", "proxy-#{application}", environment, application, %{
      "spec" => %{
        "replicas" => 1,
        "selector" => %{"matchLabels" => labels},
        "template" => %{
          "metadata" => %{"labels" => labels},
          "spec" => %{
            "automountServiceAccountToken" => false,
            "securityContext" => %{
              "runAsNonRoot" => true,
              "runAsUser" => 65_534,
              "seccompProfile" => %{"type" => "RuntimeDefault"}
            },
            "containers" => [
              %{
                "name" => "squid",
                "image" => image,
                "securityContext" => %{
                  "allowPrivilegeEscalation" => false,
                  "readOnlyRootFilesystem" => true,
                  "capabilities" => %{"drop" => ["ALL"]}
                }
              }
            ]
          }
        }
      }
    })
  end

  # An apply, an update of what is there, as `user`, its server-set fields dropped.
  defp apply_as(user, ns, object, dir) do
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

  defp pull_secret do
    %{
      "apiVersion" => "v1",
      "kind" => "Secret",
      "type" => "kubernetes.io/dockerconfigjson",
      "metadata" => %{"name" => "ehos-pull"},
      "data" => %{".dockerconfigjson" => Base.encode64(~s({"auths":{}}))}
    }
  end
end
