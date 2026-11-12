defmodule Ehos.Operator.MappedDomainTest do
  # D-155 (#1250): the operator serves a domain of the company's own that the governance plane
  # mapped to a public entry: a route of its own beside the entry's canonical address, the workload
  # at the domain only once the mapping is switched, the canonical route withdrawn only once that
  # rollout is complete and back while the mapping is removed, and the certificate reported.
  #
  # The API is a small in-memory cluster behind Ehos.Operator.KubeMock. The installation's settings
  # are test_helper.exs's, which allow `client.example`.
  use ExUnit.Case, async: true
  use Bonny.Axn.Test

  import Hammox

  alias Ehos.Operator.{DeploymentController, Environment, KubeMock, Workload}

  @moduletag evidence: "D-155"
  @moduletag :capture_log

  @namespace_uid "6c1f0e3a-0000-4000-8000-000000000000"
  # D-172: the uid of the EhosEnvironment its namespace was made for.
  @environment_uid "e7a0c2d4-0000-4000-8000-000000000000"
  @domain "ledger.client.example"
  @canonical "ledger.production.ehos.localhost"

  setup :verify_on_exit!
  setup {Ehos.SettingsStubs, :real}

  setup do
    {:ok, cluster} = Agent.start_link(fn -> %{} end)

    mock_cluster(cluster)

    put(
      cluster,
      put_in(
        Environment.namespace("production", @environment_uid, "production"),
        ["metadata", "uid"],
        @namespace_uid
      )
    )

    put(cluster, environment("production"))

    %{cluster: cluster}
  end

  describe "a mapped domain (D-155)" do
    test "is served by a route of its own beside the canonical one, with the canonical host", %{
      cluster: cluster
    } do
      result = run(:add, deployment([mapping()]))

      assert %{"status" => "True", "reason" => "Applied"} = ready(result)
      assert fetch(cluster, "Ingress", "ehos-addresses", @domain) == mapped_ingress()
      assert fetch(cluster, "Ingress", "ehos-addresses", address())
      assert phx_host(cluster) == @canonical

      assert status(result)["domains"] == [
               %{
                 "entry" => "web",
                 "name" => @domain,
                 "certificate" => %{
                   "ready" => "Unknown",
                   "reason" => "NotMade",
                   "message" => "cert-manager has not made the certificate yet."
                 },
                 "canonical" => "Served"
               }
             ]
    end

    test "runs the workload at the domain once the mapping is switched, keeping the canonical route",
         %{cluster: cluster} do
      run(:modify, deployment([mapping(switched: true)]))

      assert phx_host(cluster) == @domain
      assert fetch(cluster, "Ingress", "ehos-addresses", address())
    end

    test "withdraws the canonical route once the switched spec's rollout is complete, keeping its address",
         %{cluster: cluster} do
      run(:modify, deployment([mapping(switched: true)]))
      assert fetch(cluster, "Ingress", "ehos-addresses", address())

      result = run(:reconcile, issued(available(deployment([mapping(switched: true)]))))

      assert %{"status" => "True"} = ready(result)
      refute fetch(cluster, "Ingress", "ehos-addresses", address())
      assert fetch(cluster, "Service", "ehos-addresses", address())
      assert fetch(cluster, "Ingress", "ehos-addresses", @domain)
      assert [%{"canonical" => "Withdrawn"}] = status(result)["domains"]
    end

    # The governance plane keeps the mark in every later deployment: rolling one out leaves the
    # canonical route withdrawn, so no certificate is asked for it again.
    test "keeps the canonical route withdrawn while a later spec of an active mapping rolls out",
         %{
           cluster: cluster
         } do
      active =
        deployment([mapping(switched: true)])
        |> available()
        |> put_in(["status", "domains"], [
          %{"entry" => "web", "name" => @domain, "canonical" => "Withdrawn"}
        ])

      later =
        put_in(
          active,
          ["spec", "image"],
          "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)
        )

      # A route left there, as by a pass that stopped before it withdrew it.
      put(cluster, %{
        "kind" => "Ingress",
        "metadata" => %{
          "name" => address(),
          "namespace" => "ehos-addresses",
          "labels" =>
            Map.delete(mapped_ingress()["metadata"]["labels"], "ehos.empowered.house/mapped")
        }
      })

      result = run(:modify, later)

      assert %{"status" => "True", "reason" => "Applied"} = ready(result)
      refute fetch(cluster, "Ingress", "ehos-addresses", address())
      assert [%{"canonical" => "Withdrawn"}] = status(result)["domains"]
      assert phx_host(cluster) == @domain
    end

    test "serves the canonical route of a domain mapped anew, though another was withdrawn", %{
      cluster: cluster
    } do
      resource =
        deployment([mapping(switched: true, name: "app.client.example")])
        |> put_in(["status", "lastAvailable"], deployment([mapping()])["spec"])
        |> put_in(["status", "domains"], [
          %{"entry" => "web", "name" => @domain, "canonical" => "Withdrawn"}
        ])

      run(:modify, resource)

      assert fetch(cluster, "Ingress", "ehos-addresses", address())
    end

    test "deletes a withdrawn canonical route once, not on every pass", %{cluster: cluster} do
      resource = issued(available(deployment([mapping(switched: true)])))
      run(:reconcile, resource)
      refute fetch(cluster, "Ingress", "ehos-addresses", address())

      mock_delete_reported(self(), {:error, :not_found})

      run(:reconcile, resource)

      refute_received {:deleted, "Ingress", "ehos-addresses", _name}
    end

    # A mutating webhook or a person may add a label of their own: the route stays, and its
    # certificate is not asked for again.
    test "is kept with a label the operator does not write", %{cluster: cluster} do
      labelled = put_in(mapped_ingress(), ["metadata", "labels", "cost-centre"], "sales")
      put(cluster, labelled)

      mock_delete_reported(self(), :ok)

      run(:modify, deployment([mapping()]))

      refute_received {:deleted, "Ingress", "ehos-addresses", @domain}
    end

    # Its domain was left out and allowed again: the spec, unchanged, is still the available one,
    # and the domain's certificate is to be issued again.
    test "keeps the canonical route of a switched mapping no pass has reported issued", %{
      cluster: cluster
    } do
      result = run(:reconcile, available(deployment([mapping(switched: true)])))

      assert fetch(cluster, "Ingress", "ehos-addresses", address())
      assert [%{"canonical" => "Served"}] = status(result)["domains"]
    end

    test "keeps the canonical route of a switched mapping until its rollout is complete", %{
      cluster: cluster
    } do
      # The spec the workload last ran is the one before the mark.
      resource =
        put_in(
          deployment([mapping(switched: true)]),
          ["status", "lastAvailable"],
          deployment([mapping()])["spec"]
        )

      result = run(:reconcile, resource)

      assert fetch(cluster, "Ingress", "ehos-addresses", address())
      assert [%{"canonical" => "Served"}] = status(result)["domains"]
    end

    test "brings the canonical route back while the mapping is removed, at the domain still", %{
      cluster: cluster
    } do
      resource = available(deployment([mapping(switched: true, removing: true)]))

      result = run(:reconcile, resource)

      assert fetch(cluster, "Ingress", "ehos-addresses", address())
      assert fetch(cluster, "Ingress", "ehos-addresses", @domain)
      assert phx_host(cluster) == @domain
      assert [%{"canonical" => "Served"}] = status(result)["domains"]
    end

    test "runs the workload at the canonical host again once the mark is cleared", %{
      cluster: cluster
    } do
      run(:modify, deployment([mapping(removing: true)]))

      assert phx_host(cluster) == @canonical
    end

    test "is removed, its route with it, once the spec no longer names it", %{cluster: cluster} do
      put(cluster, mapped_ingress())

      result =
        run(
          :modify,
          put_in(deployment([]), ["status", "domains"], [
            %{"entry" => "web", "name" => @domain, "canonical" => "Served"}
          ])
        )

      refute fetch(cluster, "Ingress", "ehos-addresses", @domain)
      assert fetch(cluster, "Ingress", "ehos-addresses", address())
      refute Map.has_key?(status(result), "domains")
    end

    test "of an entry that is not the one PHX_HOST names leaves PHX_HOST alone", %{
      cluster: cluster
    } do
      resource =
        deployment([%{"entry" => "api", "name" => "api.client.example", "switched" => true}])
        |> update_in(["spec", "serves"], &(&1 ++ [api()]))
        |> available()
        |> issued()

      run(:reconcile, resource)

      assert phx_host(cluster) == @canonical
      refute fetch(cluster, "Ingress", "ehos-addresses", address("ledger-api"))
      assert fetch(cluster, "Ingress", "ehos-addresses", address())
      assert fetch(cluster, "Ingress", "ehos-addresses", "api.client.example")
    end

    test "reports the certificate as cert-manager does", %{cluster: cluster} do
      put(cluster, %{
        "kind" => "Certificate",
        "metadata" => %{"name" => "ehos-tls-" <> @domain, "namespace" => "ehos-addresses"},
        "status" => %{
          "conditions" => [
            %{
              "type" => "Ready",
              "status" => "False",
              "reason" => "Failed",
              "message" => "The certificate request has failed to complete"
            }
          ],
          "failedIssuanceAttempts" => 1,
          "lastFailureTime" => "2026-11-05T10:00:00Z"
        }
      })

      result = run(:add, deployment([mapping()]))

      assert [%{"certificate" => certificate}] = status(result)["domains"]

      assert certificate == %{
               "ready" => "False",
               "reason" => "Failed",
               "message" => "The certificate request has failed to complete",
               "failedIssuanceAttempts" => 1,
               "lastFailureTime" => "2026-11-05T10:00:00Z"
             }
    end

    # The status's schema bounds them, and a status it refuses is not written at all.
    test "reports cert-manager's reason and message within the status's bounds", %{
      cluster: cluster
    } do
      put(cluster, %{
        "kind" => "Certificate",
        "metadata" => %{"name" => "ehos-tls-" <> @domain, "namespace" => "ehos-addresses"},
        "status" => %{
          "conditions" => [
            %{
              "type" => "Ready",
              "status" => "False",
              "reason" => String.duplicate("r", 300),
              # Decomposed: a letter and a combining accent, two characters to the API server.
              "message" => String.duplicate("e\u0301", 20_000)
            }
          ]
        }
      })

      assert [%{"certificate" => certificate}] =
               status(run(:add, deployment([mapping()])))["domains"]

      assert certificate["reason"] == String.duplicate("r", 256)
      assert certificate["message"] == String.duplicate("e\u0301", 16_384)
    end

    test "stays mapped while a stalled rollout puts back a spec from before the mapping", %{
      cluster: cluster
    } do
      resource =
        deployment([mapping()])
        |> put_in(["status", "lastAvailable"], deployment([])["spec"])
        |> put_in(["status", "stalled"], 1)

      run(:reconcile, resource)

      assert fetch(cluster, "Ingress", "ehos-addresses", @domain)
    end
  end

  describe "a mapped domain the operator refuses (D-155)" do
    test "is one another application or environment holds, which it does not take over", %{
      cluster: cluster
    } do
      held =
        put_in(
          mapped_ingress(),
          ["metadata", "labels", "ehos.empowered.house/application"],
          "payroll"
        )

      put(cluster, held)

      assert %{"status" => "False", "reason" => "DomainTaken", "message" => message} =
               ready(run(:add, deployment([mapping()])))

      assert message ==
               "#{@domain} is mapped to another application or environment, so ledger in " <>
                 "production cannot have it."

      assert fetch(cluster, "Ingress", "ehos-addresses", @domain) == held
    end

    test "is one an environment of the same name made before this one left, which goes", %{
      cluster: cluster
    } do
      left =
        put_in(
          mapped_ingress(),
          ["metadata", "labels", "ehos.empowered.house/namespace-uid"],
          "00000000-0000-4000-8000-000000000000"
        )

      put(cluster, left)

      mock_apply_keeping_labels(cluster)

      assert %{"status" => "True"} = ready(run(:add, deployment([mapping()])))
      assert fetch(cluster, "Ingress", "ehos-addresses", @domain) == mapped_ingress()
    end

    test "is one mapped to another entry before, which goes", %{cluster: cluster} do
      put(
        cluster,
        put_in(
          mapped_ingress(),
          ["metadata", "labels", "ehos.empowered.house/host"],
          "ledger-api"
        )
      )

      mock_apply_keeping_labels(cluster)

      assert %{"status" => "True"} = ready(run(:add, deployment([mapping()])))
      assert fetch(cluster, "Ingress", "ehos-addresses", @domain) == mapped_ingress()
    end

    test "is not under a domain the installation allows", %{cluster: cluster} do
      result = run(:add, deployment([mapping(name: "ledger.other.example")]))

      assert %{"status" => "False", "reason" => "DomainNotAllowed", "message" => message} =
               ready(result)

      assert message ==
               "ledger.other.example is not under a domain the installation allows " <>
                 "(environments.domains.allowed), or is ehos.localhost or under it."

      refute fetch(cluster, "Ingress", "ehos-addresses", "ledger.other.example")
    end

    # An administrator took the domain out of environments.domains.allowed while it was active: the
    # rest of the deployment still rolls out, and the entry serves at its canonical host again.
    test "is left out, the rest of the deployment applied, once its domain is no longer allowed",
         %{
           cluster: cluster
         } do
      resource =
        deployment([mapping(switched: true, name: "ledger.other.example")])
        |> available()
        |> put_in(["status", "domains"], [
          %{"entry" => "web", "name" => "ledger.other.example", "canonical" => "Withdrawn"}
        ])

      result = run(:modify, resource)

      assert %{"status" => "False", "reason" => "DomainNotAllowed"} = ready(result)
      assert fetch(cluster, "Ingress", "ehos-addresses", address())
      assert phx_host(cluster) == @canonical
      refute fetch(cluster, "Ingress", "ehos-addresses", "ledger.other.example")
      refute Map.has_key?(status(result), "domains")
    end

    test "is in an ephemeral environment", %{cluster: cluster} do
      put(cluster, put_in(environment("production"), ["spec", "type"], "ephemeral"))

      assert %{"status" => "False", "reason" => "DomainNotProduction"} =
               ready(run(:add, deployment([mapping()])))

      refute fetch(cluster, "Ingress", "ehos-addresses", @domain)
    end
  end

  # A pass reads the mapped domains its spec names and its own, never every one in the installation.
  test "a deployment reads no other deployment's mapped domains" do
    mock_list_reported(self())

    run(:add, deployment([mapping()]))

    mapped =
      for {"Ingress", "ehos-addresses", %{"ehos.empowered.house/mapped" => "true"} = labels} <-
            listed(),
          do: labels

    assert mapped == [
             %{
               "app.kubernetes.io/managed-by" => "ehos-operator",
               "ehos.empowered.house/application" => "ledger",
               "ehos.empowered.house/environment" => "production",
               "ehos.empowered.house/mapped" => "true"
             }
           ]
  end

  defp listed do
    receive do
      {:listed, kind, namespace, labels} -> [{kind, namespace, labels} | listed()]
    after
      0 -> []
    end
  end

  describe "a spec's domains" do
    test "are each mapped to a public entry" do
      spec = deployment([mapping(entry: "api")])

      assert Workload.from_deployment(spec) ==
               {:error, "InvalidSpec",
                "Each of the deployment's domains is mapped to a public entry it serves."}
    end

    test "name each domain once" do
      spec =
        deployment([mapping(), mapping(entry: "api")])
        |> update_in(["spec", "serves"], &(&1 ++ [api()]))

      assert Workload.from_deployment(spec) ==
               {:error, "InvalidSpec",
                "The deployment's domains name each entry and each domain once."}
    end

    test "are lowercase A-labels" do
      for name <- ["Ledger.client.example", "ledger.client.example\n", "ledger.client.example."] do
        assert {:error, "InvalidSpec", "Each of the deployment's domains names an entry" <> _rest} =
                 Workload.from_deployment(deployment([mapping(name: name)])),
               inspect(name)
      end
    end
  end

  defp mapping(opts \\ []) do
    %{
      "entry" => Keyword.get(opts, :entry, "web"),
      "name" => Keyword.get(opts, :name, @domain),
      "switched" => Keyword.get(opts, :switched, false),
      "removing" => Keyword.get(opts, :removing, false)
    }
  end

  defp api, do: %{"name" => "api", "port" => 4002, "public" => true}

  defp deployment(domains) do
    spec =
      %{
        "application" => "ledger",
        "environment" => "production",
        "image" => "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64),
        "serves" => [%{"name" => "web", "port" => 4000, "public" => true}],
        "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"}
      }
      |> then(&if(domains == [], do: &1, else: Map.put(&1, "domains", domains)))

    %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{
        "name" => "ledger-production",
        "namespace" => "ehos-system",
        "generation" => 1,
        "finalizers" => [DeploymentController.finalizer()]
      },
      "spec" => spec,
      "status" => %{}
    }
  end

  # The spec is the one the workload last became available with (D-65).
  defp available(resource), do: put_in(resource, ["status", "lastAvailable"], resource["spec"])

  # Each mapping as an earlier pass reported it: its certificate issued, the canonical route served.
  defp issued(resource) do
    put_in(
      resource,
      ["status", "domains"],
      for mapping <- resource["spec"]["domains"] do
        %{
          "entry" => mapping["entry"],
          "name" => mapping["name"],
          "certificate" => %{"ready" => "True"},
          "canonical" => "Served"
        }
      end
    )
  end

  defp environment(name) do
    %{
      "kind" => "EhosEnvironment",
      "metadata" => %{"name" => name, "namespace" => "ehos-system", "uid" => @environment_uid},
      "spec" => %{"type" => "production"}
    }
  end

  defp mapped_ingress do
    %{
      "apiVersion" => "networking.k8s.io/v1",
      "kind" => "Ingress",
      "metadata" => %{
        "name" => @domain,
        "namespace" => "ehos-addresses",
        "labels" => %{
          "app.kubernetes.io/managed-by" => "ehos-operator",
          "ehos.empowered.house/application" => "ledger",
          "ehos.empowered.house/environment" => "production",
          "ehos.empowered.house/host" => "ledger",
          "ehos.empowered.house/namespace-uid" => @namespace_uid,
          "ehos.empowered.house/mapped" => "true"
        },
        "annotations" => %{"kubernetes.io/ingress.class" => "traefik"}
      },
      "spec" => %{
        "rules" => [
          %{
            "host" => @domain,
            "http" => %{
              "paths" => [
                %{
                  "path" => "/",
                  "pathType" => "Prefix",
                  "backend" => %{
                    "service" => %{"name" => address(), "port" => %{"name" => "web"}}
                  }
                }
              ]
            }
          }
        ],
        "tls" => [%{"hosts" => [@domain], "secretName" => "ehos-tls-" <> @domain}]
      }
    }
  end

  defp address(host_label \\ "ledger"), do: Workload.address_name(@namespace_uid, host_label)

  defp run(action, resource) do
    action
    |> axn(resource: resource, conn: %K8s.Conn{})
    |> DeploymentController.call(DeploymentController.init([]))
  end

  defp ready(result), do: Enum.find(status(result)["conditions"], &(&1["type"] == "Ready"))

  defp phx_host(cluster) do
    %{"spec" => %{"template" => %{"spec" => %{"containers" => [container | _]}}}} =
      fetch(cluster, "Deployment", "ehos-env-production", "ledger")

    Enum.find_value(container["env"], &(&1["name"] == "PHX_HOST" && &1["value"]))
  end

  defp key(%{"kind" => kind, "metadata" => metadata}),
    do: {kind, metadata["namespace"], metadata["name"]}

  defp put(cluster, manifest), do: Agent.update(cluster, &Map.put(&1, key(manifest), manifest))

  defp fetch(cluster, kind, namespace, name),
    do: Agent.get(cluster, &Map.get(&1, {kind, namespace, name}))

  # An in-memory cluster: what the operator writes it holds, and what it lists it filters by labels.
  defp mock_cluster(cluster) do
    KubeMock
    |> stub(:get, fn _conn, _api, kind, namespace, name ->
      case Agent.get(cluster, &Map.get(&1, {kind, namespace, name})) do
        nil -> {:error, :not_found}
        object -> {:ok, object}
      end
    end)
    |> stub(:create, fn _conn, manifest ->
      Agent.update(cluster, &Map.put(&1, key(manifest), manifest))
    end)
    |> stub(:apply, fn _conn, manifest ->
      Agent.update(cluster, &Map.put(&1, key(manifest), manifest))
    end)
    |> stub(:list, fn _conn, _api, kind, namespace, labels ->
      {:ok,
       cluster
       |> Agent.get(& &1)
       |> Enum.filter(fn {{k, ns, _name}, object} ->
         k == kind and ns == namespace and
           Enum.all?(labels, fn {key, value} -> object["metadata"]["labels"][key] == value end)
       end)
       |> Enum.map(fn {_key, object} -> object end)}
    end)
    |> stub(:delete, fn _conn, _api, kind, namespace, name ->
      Agent.get_and_update(cluster, &removed(&1, {kind, namespace, name}))
    end)
    |> stub(:put_finalizers, fn _conn, _object, _finalizers -> :ok end)
    |> stub(:apply_status, fn _conn, _object -> :ok end)
  end

  defp removed(state, key) do
    if Map.has_key?(state, key),
      do: {:ok, Map.delete(state, key)},
      else: {{:error, :not_found}, state}
  end

  # As the operator's admission policy does: an address in ehos-addresses keeps its labels.
  defp mock_apply_keeping_labels(cluster) do
    stub(KubeMock, :apply, fn _conn, manifest ->
      %{"metadata" => %{"name" => name, "labels" => wanted}} = manifest

      case fetch(cluster, "Ingress", "ehos-addresses", name) do
        %{"metadata" => %{"labels" => labels}} when labels != wanted ->
          {:error, {:invalid, "An address keeps its labels."}}

        _other ->
          put(cluster, manifest)
      end
    end)
  end

  # Every deletion answers `answer`, and `test` receives what it named.
  defp mock_delete_reported(test, answer) do
    stub(KubeMock, :delete, fn _conn, _api, kind, namespace, name ->
      send(test, {:deleted, kind, namespace, name})
      answer
    end)
  end

  # Every list is empty, and `test` receives what it asked for.
  defp mock_list_reported(test) do
    stub(KubeMock, :list, fn _conn, _api, kind, namespace, labels ->
      send(test, {:listed, kind, namespace, labels})
      {:ok, []}
    end)
  end
end
