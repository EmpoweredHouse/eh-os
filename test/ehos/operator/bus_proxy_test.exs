defmodule Ehos.Operator.BusProxyTest do
  # D-206 (#1969): what an application's bus proxy holds, the rights its NATS user is given, the
  # configuration the proxy reads, and the objects it runs as. That the rule and the user hold in a
  # cluster is CI's Cluster job's (test/cluster/bus_proxy_per_application_test.exs).
  use ExUnit.Case, async: true

  alias Ehos.BusProxy.Config
  alias Ehos.Operator.{BusProxy, Workload}
  alias Ehos.Operator.Nats.{Jwt, Nkey, Streams}

  @moduletag evidence: "D-206"

  @names %{application: "billing", environment: "production"}
  @issued "billing.invoice_issued.v1"
  @refunded "office.refund_paid.v1"
  @nats_labels %{
    "app.kubernetes.io/name" => "ehos",
    "app.kubernetes.io/instance" => "ehos",
    "app.kubernetes.io/component" => "nats"
  }

  defp settings do
    %{
      Ehos.OperatorSettings.environment()
      | events: %{
          "namespace" => "ehos-system",
          "podLabels" => @nats_labels,
          "ports" => [%{"port" => 4222, "protocol" => "TCP"}]
        }
    }
  end

  defp v1,
    do: %{
      "publishes" => [%{"name" => @issued, "fields" => ["total", "invoice_id"]}],
      "subscribes" => [%{"name" => @refunded, "consumers" => ["billing.ledger:inbox:refunds"]}]
    }

  # One CA and one user for the module, so two configurations made from them are comparable.
  %{cert: ca} = :public_key.pkix_test_root_cert(~c"EHOS test CA", [])
  @ca ca
  @seed Ehos.Operator.Nats.Nkey.new(:user)

  defp nats,
    do: %{
      url: "tls://ehos-nats.ehos-system.svc.cluster.local:4222",
      ca: @ca,
      jwt: "a.b.c",
      seed: @seed
    }

  describe "what a proxy holds" do
    test "is each spec's publications, listed apart, and their consumers once each" do
      v2 = %{
        "publishes" => [
          %{"name" => @issued, "fields" => ["invoice_id"]},
          %{"name" => "billing.invoice_voided.v1", "fields" => []}
        ],
        "subscribes" => v1()["subscribes"]
      }

      assert BusProxy.held("billing", [v2, v1()]) ==
               {:ok,
                %{
                  publishes: [
                    %{name: @issued, fields: ["invoice_id"]},
                    %{name: @issued, fields: ["invoice_id", "total"]},
                    %{name: "billing.invoice_voided.v1", fields: []}
                  ],
                  consumers: [
                    %{
                      consumer: "billing.ledger:inbox:refunds",
                      name: @refunded,
                      stream: "office",
                      durable:
                        Streams.consumer_name(
                          "billing",
                          @refunded,
                          "billing.ledger:inbox:refunds"
                        )
                    }
                  ]
                }}
    end

    test "is nothing for specs that neither publish nor subscribe" do
      assert {:ok, held} = BusProxy.held("billing", [%{}, %{"publishes" => []}])
      refute BusProxy.any?(held)
    end

    test "refuses a name not the application's own, or a consumer of another's" do
      for spec <- [
            %{"subscribes" => [%{"name" => @refunded, "consumers" => []}]},
            %{"subscribes" => [%{"name" => @refunded}]},
            %{"publishes" => [%{"name" => @issued}]},
            %{"publishes" => [%{"name" => "office.invoice_issued.v1", "fields" => []}]},
            %{"publishes" => [%{"name" => @issued, "fields" => ["Total"]}]},
            %{"subscribes" => [%{"name" => @issued, "consumers" => ["billing.l:inbox:a"]}]},
            %{"subscribes" => [%{"name" => @refunded, "consumers" => ["office.l:inbox:a"]}]}
          ] do
        assert {:error, _message} = BusProxy.held("billing", [spec]), inspect(spec)
      end
    end
  end

  test "the user may publish its names, and fetch and acknowledge its consumers by name alone" do
    {:ok, held} = BusProxy.held("billing", [v1()])
    durable = Streams.consumer_name("billing", @refunded, "billing.ledger:inbox:refunds")

    assert BusProxy.rights(held) == [
             "$JS.ACK.office.#{durable}.>",
             "$JS.API.CONSUMER.MSG.NEXT.office.#{durable}",
             @issued
           ]
  end

  # NATS holds a client's CONNECT, which carries its user's JWT, to the control line's limit, which
  # the chart's server is configured with (#2001).
  describe "what a proxy's user may hold" do
    test "is the control line the chart's NATS server takes" do
      config = File.read!("deploy/charts/ehos/templates/events-nats.yaml")

      assert config =~ "max_control_line: #{BusProxy.max_control_line()}\n"
    end

    test "fits CONNECT within that line at the most a proxy may hold" do
      %{all: all} = BusProxy.max_rights()
      # A name of 250 bytes takes 253 in the list: its quotes and separator.
      held = %{publishes: names(div(all, 253), 250), consumers: []}
      seed = Nkey.new(:user)

      jwt =
        Jwt.user(Nkey.new(:account), Nkey.public_key(seed),
          name: "largest",
          issued_at: ~U[2026-11-30 00:00:00Z],
          expires_at: ~U[2026-12-30 00:00:00Z],
          publish: BusProxy.rights(held),
          subscribe: ["_INBOX.#{Nkey.public_key(seed)}.>"]
        )

      assert BusProxy.rights_size(held) > all - 300
      assert BusProxy.rights_size(held) <= all
      assert byte_size(jwt) + 4_096 < BusProxy.max_control_line()
    end

    test "fits CONNECT within that line for a rollout's union of two versions at their share" do
      %{version: version} = BusProxy.max_rights()
      count = div(version, 243)
      {:ok, one} = BusProxy.held("billing", [%{"publishes" => spec_names(count, 240)}])

      {:ok, other} =
        BusProxy.held("billing", [
          %{
            "publishes" =>
              for(
                %{"name" => n} = p <- spec_names(count, 240),
                do: %{p | "name" => String.replace(n, "billing.e", "billing.f")}
              )
          }
        ])

      union = BusProxy.union(one, other)
      seed = Nkey.new(:user)

      jwt =
        Jwt.user(Nkey.new(:account), Nkey.public_key(seed),
          name: "union",
          issued_at: ~U[2026-11-30 00:00:00Z],
          expires_at: ~U[2026-12-30 00:00:00Z],
          publish: BusProxy.rights(union),
          subscribe: ["_INBOX.#{Nkey.public_key(seed)}.>"]
        )

      assert BusProxy.fits(union) == :ok
      assert byte_size(jwt) + 4_096 < BusProxy.max_control_line()
    end

    test "counts each subject as the JWT lists it, a durable consumer's two included" do
      {:ok, held} = BusProxy.held("billing", [v1()])

      assert BusProxy.rights_size(held) ==
               held |> BusProxy.rights() |> Enum.map(&(byte_size(&1) + 3)) |> Enum.sum()

      assert length(BusProxy.rights(held)) == 3
    end

    test "is a quarter of it for one version, and is refused past it with the sizes" do
      %{version: version} = BusProxy.max_rights()
      fitting = %{"publishes" => spec_names(div(version, 243), 240)}
      over = %{"publishes" => spec_names(div(version, 243) + 1, 240)}

      assert BusProxy.version_fits("billing", fitting) == :ok
      assert {:error, message} = BusProxy.version_fits("billing", over)
      assert message =~ "one version may take #{version}"
    end

    test "is refused for the versions a rollout holds together past the whole" do
      %{all: all} = BusProxy.max_rights()

      assert BusProxy.fits(%{publishes: names(div(all, 253), 250), consumers: []}) == :ok

      assert {:error, message} =
               BusProxy.fits(%{publishes: names(div(all, 253) + 1, 250), consumers: []})

      assert message =~ "it may hold #{all}"
    end
  end

  defp names(count, length),
    do: for(n <- 1..count, do: %{name: name(n, length), fields: []})

  defp spec_names(count, length),
    do: for(n <- 1..count, do: %{"name" => name(n, length), "fields" => []})

  # A name of billing's own, `length` bytes long, ending in its version.
  defp name(n, length) do
    head = "billing.e#{n}_"
    head <> String.duplicate("x", length - byte_size(head) - 3) <> ".v1"
  end

  test "the configuration is one the bus-proxy role reads, holding the union of the fields" do
    {:ok, held} =
      BusProxy.held("billing", [
        v1(),
        %{"publishes" => [%{"name" => @issued, "fields" => ["currency"]}]}
      ])

    assert {:ok, config} = Config.parse(BusProxy.config(@names, held, nats()))

    assert config.application == "billing"
    assert config.environment == "production"
    assert config.host == "ehos-nats.ehos-system.svc.cluster.local"
    assert config.port == 4222
    assert config.ca == nats().ca
    assert config.seed.() == @seed

    assert config.publishes == %{
             @issued => MapSet.new(["currency", "invoice_id", "total"])
           }

    assert Map.keys(config.consumers) == [{"billing.ledger:inbox:refunds", @refunded}]
  end

  test "a Secret with no configuration holds none" do
    assert BusProxy.config_of(%{"data" => %{}}) == :error
    assert BusProxy.config_of(%{"data" => %{"config.json" => Base.encode64("{}")}}) == {:ok, "{}"}
  end

  test "the same holdings make the same configuration, so a pass that changes nothing rolls nothing" do
    {:ok, held} = BusProxy.held("billing", [v1()])
    assert BusProxy.config(@names, held, nats()) == BusProxy.config(@names, held, nats())
  end

  describe "its objects" do
    setup do
      {:ok, held} = BusProxy.held("billing", [v1()])
      config = BusProxy.config(@names, held, nats())
      objects = BusProxy.objects(@names, settings(), config, :production)

      %{
        config: config,
        objects: Map.new(objects, &{&1["kind"], &1}),
        order: Enum.map(objects, & &1["kind"])
      }
    end

    test "are its configuration, its address, its rule and the proxy, in ehos-bus", c do
      assert c.order == ["Secret", "Service", "NetworkPolicy", "Deployment"]

      for {_kind, object} <- c.objects do
        assert object["metadata"]["namespace"] == "ehos-bus"
        assert object["metadata"]["name"] == BusProxy.name(@names)

        assert object["metadata"]["labels"] == %{
                 "app.kubernetes.io/managed-by" => "ehos-operator",
                 "app.kubernetes.io/component" => "bus-proxy",
                 "ehos.empowered.house/application" => "billing",
                 "ehos.empowered.house/environment" => "production"
               }
      end

      assert c.objects["Secret"]["stringData"] == %{"config.json" => c.config}
    end

    test "the rule admits in the application's workload alone, and out DNS and NATS alone", c do
      dns = settings().dns

      assert c.objects["NetworkPolicy"]["spec"] == %{
               "podSelector" => %{"matchLabels" => BusProxy.selector(@names)},
               "policyTypes" => ["Ingress", "Egress"],
               "ingress" => [
                 %{
                   "from" => [
                     %{
                       "namespaceSelector" => %{
                         "matchLabels" => %{
                           "kubernetes.io/metadata.name" => "ehos-env-production"
                         }
                       },
                       "podSelector" => %{
                         "matchLabels" => %{
                           "ehos.empowered.house/application" => "billing",
                           "app.kubernetes.io/component" => "workload"
                         }
                       }
                     }
                   ],
                   "ports" => [%{"port" => 8080, "protocol" => "TCP"}]
                 }
               ],
               "egress" => [
                 %{
                   "to" => [
                     %{
                       "namespaceSelector" => %{
                         "matchLabels" => %{"kubernetes.io/metadata.name" => dns["namespace"]}
                       },
                       "podSelector" => %{"matchLabels" => dns["podLabels"]}
                     }
                   ],
                   "ports" => dns["ports"]
                 },
                 %{
                   "to" => [
                     %{
                       "namespaceSelector" => %{
                         "matchLabels" => %{"kubernetes.io/metadata.name" => "ehos-system"}
                       },
                       "podSelector" => %{"matchLabels" => @nats_labels}
                     }
                   ],
                   "ports" => [%{"port" => 4222, "protocol" => "TCP"}]
                 }
               ]
             }
    end

    test "the proxy is EHOS's image in the bus-proxy role, with no token and a read-only root",
         c do
      spec = c.objects["Deployment"]["spec"]["template"]["spec"]
      [container] = spec["containers"]

      assert spec["automountServiceAccountToken"] == false
      # D-243: no variable for each Service in the namespace; the env below is the whole of it.
      assert spec["enableServiceLinks"] == false
      assert container["image"] == settings().image
      assert container["securityContext"]["readOnlyRootFilesystem"] == true
      # D-224: in the image's /app/bin, where the code server looks for a module first.
      assert Map.take(container, ["workingDir", "envFrom"]) == %{}

      assert container["env"] == [
               %{"name" => "EHOS_ROLE", "value" => "bus-proxy"},
               %{"name" => "EHOS_BUS_PROXY_CONFIG", "value" => "/etc/ehos/bus/config.json"},
               %{"name" => "EHOS_BUS_PROXY_PORT", "value" => "8080"}
             ]

      assert container["readinessProbe"]["httpGet"]["path"] == "/health/ready"
      assert container["livenessProbe"]["httpGet"]["path"] == "/health/live"

      # Liveness waits for the release to start, up to 180 seconds.
      assert container["startupProbe"] == %{
               "httpGet" => %{"path" => "/health/live", "port" => "http"},
               "timeoutSeconds" => 5,
               "periodSeconds" => 2,
               "failureThreshold" => 90
             }

      # Measured on a server with two applications (#2072): about 240 MiB at rest. No CPU limit,
      # and the 50m of a pod of EHOS's release (D-241).
      assert container["resources"] == %{
               "requests" => %{"cpu" => "50m", "memory" => "256Mi", "ephemeral-storage" => "16Mi"},
               "limits" => %{"memory" => "1Gi", "ephemeral-storage" => "64Mi"}
             }

      assert container["resources"] == BusProxy.resources()

      assert Enum.find(spec["volumes"], &(&1["name"] == "configuration")) == %{
               "name" => "configuration",
               "secret" => %{"secretName" => BusProxy.name(@names), "defaultMode" => 0o440}
             }

      assert spec["priorityClassName"] == settings().priority.production
    end

    test "its pods carry the configuration's digest, so another configuration is a new pod", c do
      digest = :crypto.hash(:sha256, c.config) |> Base.encode16(case: :lower)

      assert c.objects["Deployment"]["spec"]["template"]["metadata"]["annotations"] == %{
               "ehos.empowered.house/config" => digest
             }
    end
  end

  test "the workload is given its proxy's address, and a rule out to it alone" do
    assert BusProxy.url(@names) ==
             "http://#{BusProxy.name(@names)}.ehos-bus.svc.cluster.local:8080"

    assert BusProxy.workload_policy(@names)["spec"] == %{
             "podSelector" => %{"matchLabels" => Workload.selector(@names)},
             "policyTypes" => ["Egress"],
             "egress" => [
               %{
                 "to" => [
                   %{
                     "namespaceSelector" => %{
                       "matchLabels" => %{"kubernetes.io/metadata.name" => "ehos-bus"}
                     },
                     "podSelector" => %{"matchLabels" => BusProxy.selector(@names)}
                   }
                 ],
                 "ports" => [%{"port" => 8080, "protocol" => "TCP"}]
               }
             ]
           }
  end

  test "each application and environment has a proxy of its own name" do
    names =
      for application <- ["billing", "office"],
          environment <- ["production", "try-1"],
          do: BusProxy.name(%{application: application, environment: environment})

    assert length(Enum.uniq(names)) == 4
    assert Enum.all?(names, &(byte_size(&1) <= 63))
  end
end
