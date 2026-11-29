defmodule Ehos.Cluster.OperatorBusAdmissionTest do
  # D-206 (#1969): what may be written in ehos-bus, the namespace of the applications' bus proxies,
  # and which bus proxy an environment's rule may name. The objects are those
  # `Ehos.Operator.BusProxy` makes, so what the operator writes is what admission is shown to take.
  # Each request is made as its service account, with --dry-run=server, so the API server admits it
  # in full and nothing is written; each refusal names the policy that refuses it.
  use Ehos.ClusterCase, async: true

  alias Ehos.Operator.BusProxy

  @moduletag :tmp_dir
  @moduletag evidence: "D-206"

  @bus "ehos-bus"
  @writes "ehos-operator-writes"
  @writers "ehos-bus-proxies-writers"
  @network "ehos-environment-network"

  setup_all do
    name = "cluster-test-#{System.unique_integer([:positive])}"
    managed = "ehos-env-#{name}"
    dir = Path.join(System.tmp_dir!(), "ehos-bus-admission-#{System.unique_integer([:positive])}")

    kubectl!(["-n", namespace(), "apply", "-f", write!(environment(name), dir)])

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])
      File.rm_rf!(dir)
    end)

    await("#{managed}'s ehos-default-deny was not made", 60, fn ->
      match?({_output, 0}, kubectl(["-n", managed, "get", "networkpolicy", "ehos-default-deny"]))
    end)

    settings = %{
      Ehos.OperatorSettings.environment()
      | image: ehos_image(),
        events: %{
          "namespace" => namespace(),
          "podLabels" => %{
            "app.kubernetes.io/name" => "ehos",
            "app.kubernetes.io/instance" => "ehos",
            "app.kubernetes.io/component" => "nats"
          },
          "ports" => [%{"port" => 4222, "protocol" => "TCP"}]
        }
    }

    %{
      environment: name,
      managed: managed,
      operator: service_account("operator"),
      settings: settings
    }
  end

  defp objects(context, application) do
    names = %{application: application, environment: context.environment}

    BusProxy.objects(names, context.settings, ~s({"application":"#{application}"}), nil)
    |> Map.new(&{&1["kind"], &1})
  end

  test "ehos-bus is the chart's, restricted, and denies every pod both ways" do
    labels =
      kubectl!(["get", "namespace", @bus, "-o", "jsonpath={.metadata.labels}"])
      |> last_line()
      |> Jason.decode!()

    assert labels["pod-security.kubernetes.io/enforce"] == "restricted"
    refute labels["app.kubernetes.io/managed-by"] == "ehos-operator"

    deny =
      kubectl!(["-n", @bus, "get", "networkpolicy", "ehos-default-deny", "-o", "json"])
      |> Jason.decode!()

    assert deny["spec"]["podSelector"] == %{}
    assert Enum.sort(deny["spec"]["policyTypes"]) == ["Egress", "Ingress"]
  end

  describe "the operator, in ehos-bus" do
    test "writes a proxy's configuration, address, rule and Deployment as the operator makes them",
         context do
      for {kind, object} <- objects(context, "office") do
        assert create_as(context.operator, @bus, object, context.tmp_dir) == :allowed, kind
      end
    end

    test "a proxy's Deployment runs EHOS's image in the bus-proxy role, with its own Secret alone",
         context do
      good = objects(context, "office")["Deployment"]
      container = ["spec", "template", "spec", "containers", Access.at(0)]

      for bad <- [
            put_in(
              good,
              container ++ ["image"],
              "ghcr.io/empoweredhouse/other@sha256:" <> String.duplicate("b", 64)
            ),
            put_in(good, container ++ ["env"], [%{"name" => "EHOS_ROLE", "value" => "operator"}]),
            update_in(
              good,
              container ++ ["env"],
              &(&1 ++ [%{"name" => "EHOS_ROLE", "value" => "operator"}])
            ),
            put_in(good, container ++ ["command"], ["/app/bin/ehos", "eval", "IO.puts(1)"]),
            update_in(good, container ++ ["volumeMounts"], fn mounts ->
              for mount <- mounts,
                  do:
                    if(mount["name"] == "configuration",
                      do: Map.put(mount, "mountPath", "/app/bin"),
                      else: mount
                    )
            end),
            put_in(good, container ++ ["lifecycle"], %{
              "postStart" => %{"exec" => %{"command" => ["/app/bin/ehos", "eval", "IO.puts(1)"]}}
            }),
            put_in(good, container ++ ["livenessProbe"], %{
              "exec" => %{"command" => ["/app/bin/ehos", "eval", "IO.puts(1)"]}
            }),
            update_in(
              good,
              container ++ ["env"],
              &(&1 ++ [%{"name" => "ERL_AFLAGS", "value" => "-eval halt()."}])
            ),
            update_in(good, container ++ ["env"], fn env ->
              env ++
                [
                  %{
                    "name" => "SEED",
                    "valueFrom" => %{
                      "secretKeyRef" => %{"name" => "ehos-bus-other", "key" => "config.json"}
                    }
                  }
                ]
            end),
            update_in(good, ["spec", "template", "spec", "volumes"], fn volumes ->
              [%{"name" => "other", "secret" => %{"secretName" => "ehos-bus-other"}} | volumes]
            end),
            put_in(good, ["spec", "template", "spec", "automountServiceAccountToken"], true),
            good
            |> put_in(
              ["spec", "template", "metadata", "labels"],
              BusProxy.selector(%{application: "billing", environment: context.environment})
            )
            |> put_in(
              ["spec", "selector", "matchLabels"],
              BusProxy.selector(%{application: "billing", environment: context.environment})
            )
          ] do
        assert create_as(context.operator, @bus, bad, context.tmp_dir) == {:denied, @writes}
      end
    end

    test "a proxy's rule reaches only DNS and NATS, and admits only its own workload", context do
      rule = objects(context, "office")["NetworkPolicy"]

      for bad <- [
            put_in(rule, ["spec", "egress"], [
              %{"to" => [%{"ipBlock" => %{"cidr" => "0.0.0.0/0"}}]}
            ]),
            put_in(rule, ["spec", "egress"], [
              %{
                "to" => [
                  %{
                    "namespaceSelector" => %{
                      "matchLabels" => %{"kubernetes.io/metadata.name" => @bus}
                    },
                    "podSelector" => %{
                      "matchLabels" => %{"app.kubernetes.io/component" => "bus-proxy"}
                    }
                  }
                ]
              }
            ]),
            put_in(
              rule,
              ["spec", "ingress"],
              objects(context, "billing")["NetworkPolicy"]["spec"]["ingress"]
            ),
            put_in(rule, ["spec", "policyTypes"], ["Ingress"]),
            # Every port of NATS's pods, or one rule for DNS and NATS together.
            update_in(rule, ["spec", "egress", Access.at(1)], &Map.delete(&1, "ports")),
            put_in(rule, ["spec", "egress"], [
              %{
                "to" =>
                  get_in(rule, ["spec", "egress", Access.at(0), "to"]) ++
                    get_in(rule, ["spec", "egress", Access.at(1), "to"]),
                "ports" => [%{"port" => 4222, "protocol" => "TCP"}]
              }
            ])
          ] do
        assert create_as(context.operator, @bus, bad, context.tmp_dir) == {:denied, @writes},
               inspect(bad["spec"])
      end
    end

    test "writes nothing unlabelled, and no Secret of another type", context do
      secret = objects(context, "office")["Secret"]

      assert create_as(
               context.operator,
               @bus,
               update_in(secret, ["metadata"], &Map.delete(&1, "labels")),
               context.tmp_dir
             ) == {:denied, @writes}

      assert create_as(
               context.operator,
               @bus,
               Map.put(secret, "type", "example.com/other"),
               context.tmp_dir
             ) ==
               {:denied, @writes}
    end
  end

  test "no other service account writes in ehos-bus", context do
    assert create_as(
             "system:serviceaccount:cnpg-system:cnpg-cloudnative-pg",
             @bus,
             objects(context, "office")["Service"],
             context.tmp_dir
           ) == {:denied, @writers}
  end

  describe "an environment's rule" do
    test "names the selected application's own bus proxy there", context do
      own = BusProxy.workload_policy(%{application: "office", environment: context.environment})

      assert create_as(
               context.operator,
               context.managed,
               Map.put(own, "metadata", %{"name" => "ehos-bus-office"}),
               context.tmp_dir
             ) ==
               :allowed
    end

    test "names no other application's bus proxy, nor one of another environment", context do
      for {application, environment} <- [
            {"billing", context.environment},
            {"office", "production"}
          ] do
        other = BusProxy.workload_policy(%{application: application, environment: environment})

        rule =
          other
          |> Map.put("metadata", %{"name" => "ehos-bus-office"})
          |> put_in(
            ["spec", "podSelector", "matchLabels"],
            %{
              "ehos.empowered.house/application" => "office",
              "app.kubernetes.io/component" => "workload"
            }
          )

        assert create_as(context.operator, context.managed, rule, context.tmp_dir) ==
                 {:denied, @network}
      end
    end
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
end
