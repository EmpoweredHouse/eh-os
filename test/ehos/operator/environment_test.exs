defmodule Ehos.Operator.EnvironmentTest do
  # D-55: what the operator makes for an environment.
  use ExUnit.Case, async: true

  alias Ehos.Operator.Environment

  @moduletag evidence: "D-55"

  doctest Environment

  @settings_json Jason.encode!(%{
                   "quota" => %{"pods" => "20", "requests.cpu" => "2"},
                   "limits" => [
                     %{
                       "type" => "Container",
                       "defaultRequest" => %{"cpu" => "100m"},
                       "default" => %{"memory" => "512Mi"}
                     }
                   ],
                   "ingressController" => %{
                     "namespace" => "kube-system",
                     "podLabels" => %{"app.kubernetes.io/name" => "traefik"},
                     "ports" => [%{"port" => 8443, "protocol" => "TCP"}]
                   },
                   "dns" => %{
                     "namespace" => "kube-system",
                     "podLabels" => %{"k8s-app" => "kube-dns"},
                     "ports" => [%{"port" => 53, "protocol" => "UDP"}]
                   },
                   "databaseRoles" => %{
                     "ownerConnectionLimit" => 5,
                     "runtimeConnectionLimit" => 20
                   },
                   "domain" => "ehos.localhost",
                   "issuer" => "https://ehos.localhost",
                   "ingress" => %{"className" => "", "annotations" => %{}, "tls" => false},
                   "ehosCa" => true,
                   "signIn" => %{"absolute" => 43_200, "idle" => 3_600},
                   "tmpSizeLimit" => "512Mi",
                   "ephemeral" => %{
                     "quota" => %{"pods" => "6", "requests.cpu" => "500m"},
                     "limits" => [
                       %{
                         "type" => "Container",
                         "defaultRequest" => %{"cpu" => "100m", "memory" => "128Mi"},
                         "default" => %{"memory" => "256Mi"},
                         "max" => %{"memory" => "1Gi"}
                       }
                     ],
                     "ceiling" => %{"pods" => "20", "requests.cpu" => "2"}
                   }
                 })

  @image "ghcr.io/empoweredhouse/ehos@sha256:" <> String.duplicate("e", 64)

  defp settings do
    {:ok, settings} =
      Environment.settings(
        @settings_json,
        {"ehos-system", "ehos-operator"},
        "ehos-operator-namespace",
        @image
      )

    settings
  end

  defp labels(manifest), do: manifest["metadata"]["labels"]

  # D-172: the uid of the EhosEnvironment a namespace is made for.
  @uid "e7a0c2d4-0000-4000-8000-000000000000"

  describe "the namespace" do
    test "is ehos-env-<name>, labelled as the operator's, the environment's, its object's and its type" do
      namespace = Environment.namespace("production", @uid, "production")

      assert namespace["metadata"]["name"] == "ehos-env-production"

      assert Map.reject(labels(namespace), fn {label, _} -> label =~ "pod-security" end) == %{
               "app.kubernetes.io/managed-by" => "ehos-operator",
               "ehos.empowered.house/environment" => "production",
               "ehos.empowered.house/environment-uid" => @uid,
               "ehos.empowered.house/environment-type" => "production"
             }

      # D-174: an ephemeral environment's says so, which lets the operator delete it on its own.
      assert labels(Environment.namespace("trial", @uid, "ephemeral"))[
               "ehos.empowered.house/environment-type"
             ] == "ephemeral"
    end

    test "enforces, audits and warns Pod Security restricted, and names no version" do
      pod_security =
        for {"pod-security.kubernetes.io/" <> mode, level} <-
              labels(Environment.namespace("p", @uid, "ephemeral")),
            into: %{},
            do: {mode, level}

      assert pod_security == %{
               "enforce" => "restricted",
               "audit" => "restricted",
               "warn" => "restricted"
             }
    end

    test "is recognised as the operator's only for the environment it was made for" do
      namespace = Environment.namespace("production", @uid, "production")

      assert Environment.ours?(namespace, "production")
      refute Environment.ours?(namespace, "staging")
      refute Environment.ours?(%{"metadata" => %{"name" => "ehos-env-production"}}, "production")

      refute Environment.ours?(
               put_in(namespace, ["metadata", "labels", "app.kubernetes.io/managed-by"], "Helm"),
               "production"
             )
    end

    @tag evidence: "D-172"
    test "is its object's only, not another's of the same name" do
      namespace = Environment.namespace("production", @uid, "production")

      assert Environment.ours?(namespace, "production", @uid)
      refute Environment.ours?(namespace, "production", "another-uid")
      refute Environment.ours?(namespace, "staging", @uid)
    end

    @tag evidence: "D-172"
    test "made before the uid label, is the environment's by its name" do
      namespace =
        update_in(
          Environment.namespace("production", @uid, "production"),
          ["metadata", "labels"],
          &Map.delete(&1, "ehos.empowered.house/environment-uid")
        )

      assert Environment.ours?(namespace, "production", @uid)
      assert Environment.ours?(namespace, "production", "another-uid")
    end
  end

  test "the RoleBinding binds the namespace role to the operator's own account, and nothing else" do
    binding = Environment.role_binding("production", settings())

    assert binding["metadata"]["namespace"] == "ehos-env-production"

    assert binding["roleRef"] == %{
             "apiGroup" => "rbac.authorization.k8s.io",
             "kind" => "ClusterRole",
             "name" => "ehos-operator-namespace"
           }

    assert binding["subjects"] == [
             %{
               "kind" => "ServiceAccount",
               "name" => "ehos-operator",
               "namespace" => "ehos-system"
             }
           ]
  end

  describe "the contents" do
    setup do
      settings = settings()
      contents = Environment.contents("production", settings, settings.quota, settings.limits)

      %{
        contents: contents,
        by_name: Map.new(contents, &{{&1["kind"], &1["metadata"]["name"]}, &1})
      }
    end

    test "are in the environment's namespace, each labelled as the operator's", %{
      contents: contents
    } do
      for manifest <- contents do
        assert manifest["metadata"]["namespace"] == "ehos-env-production"
        assert labels(manifest)["app.kubernetes.io/managed-by"] == "ehos-operator"
        assert labels(manifest)["ehos.empowered.house/environment"] == "production"
      end
    end

    test "carry the chart's quota and limits", %{by_name: by_name} do
      assert by_name[{"ResourceQuota", "ehos-environment"}]["spec"] ==
               %{"hard" => %{"pods" => "20", "requests.cpu" => "2"}}

      assert by_name[{"LimitRange", "ehos-environment"}]["spec"]["limits"] ==
               [
                 %{
                   "type" => "Container",
                   "defaultRequest" => %{"cpu" => "100m"},
                   "default" => %{"memory" => "512Mi"}
                 }
               ]
    end

    # #586: a quota that starts bounding a resource refuses every pod made before the default for
    # it is there, so the limits come first.
    test "give the limits before the quota", %{contents: contents} do
      kinds = Enum.map(contents, & &1["kind"])
      limits = Enum.find_index(kinds, &(&1 == "LimitRange"))
      quota = Enum.find_index(kinds, &(&1 == "ResourceQuota"))

      assert limits < quota
    end

    test "deny every pod's traffic both ways, then allow the namespace itself", %{
      by_name: by_name
    } do
      deny = by_name[{"NetworkPolicy", "ehos-default-deny"}]["spec"]

      assert deny == %{"podSelector" => %{}, "policyTypes" => ["Ingress", "Egress"]}

      same = by_name[{"NetworkPolicy", "ehos-allow-same-namespace"}]["spec"]

      assert same == %{
               "podSelector" => %{
                 "matchExpressions" => [
                   %{
                     "key" => "ehos.empowered.house/kind",
                     "operator" => "NotIn",
                     "values" => ["service"]
                   }
                 ]
               },
               "policyTypes" => ["Ingress", "Egress"],
               "ingress" => [%{"from" => [%{"podSelector" => %{}}]}],
               "egress" => [%{"to" => [%{"podSelector" => %{}}]}]
             }
    end

    # D-175: a utility service's pods open no connection to the environment's pods, and no rule of
    # the environment admits any pod to them: only a service agreement's rule does
    # (Ehos.Operator.Workload.callers_policy/1). No rule that selects them admits anything out but
    # DNS, the ingress controller and the collector, which select every pod.
    test "admit no pod to a utility service's pods, and let them send the namespace nothing", %{
      contents: contents,
      by_name: by_name
    } do
      refute Map.has_key?(by_name, {"NetworkPolicy", "ehos-admit-same-namespace-to-services"})

      from_the_namespace =
        for %{"kind" => "NetworkPolicy", "spec" => spec} <- contents,
            _rule <- Map.get(spec, "ingress", []),
            do: spec["podSelector"]

      assert from_the_namespace == [same_namespace_selector()]

      to_the_namespace =
        for %{"kind" => "NetworkPolicy", "spec" => spec} <- contents,
            rule <- Map.get(spec, "egress", []),
            peer <- rule["to"],
            not Map.has_key?(peer, "namespaceSelector"),
            do: spec["podSelector"]

      assert to_the_namespace == [same_namespace_selector()]
      assert Environment.retired_policies() == ["ehos-admit-same-namespace-to-services"]
    end

    test "allow egress to DNS and to the ingress controller's TLS port, and nowhere else", %{
      contents: contents,
      by_name: by_name
    } do
      dns = by_name[{"NetworkPolicy", "ehos-allow-dns"}]["spec"]

      assert dns["policyTypes"] == ["Egress"]

      assert dns["egress"] == [
               %{
                 "to" => [
                   %{
                     "namespaceSelector" => %{
                       "matchLabels" => %{"kubernetes.io/metadata.name" => "kube-system"}
                     },
                     "podSelector" => %{"matchLabels" => %{"k8s-app" => "kube-dns"}}
                   }
                 ],
                 "ports" => [%{"port" => 53, "protocol" => "UDP"}]
               }
             ]

      ingress = by_name[{"NetworkPolicy", "ehos-allow-ingress-controller"}]["spec"]
      assert [%{"ports" => [%{"port" => 8443, "protocol" => "TCP"}]}] = ingress["egress"]
      refute Map.has_key?(ingress, "ingress")

      policies = for %{"kind" => "NetworkPolicy"} = policy <- contents, do: policy
      assert length(policies) == 4
    end

    # D-93: a workload reaches the log collector's OTLP port, and nothing else in ehos-system.
    test "allow egress to the log collector's port when the installation collects logs" do
      collector = %{
        "namespace" => "ehos-system",
        "podLabels" => %{"app.kubernetes.io/component" => "telemetry-collector"},
        "ports" => [%{"port" => 4318, "protocol" => "TCP"}],
        "endpoint" => "http://ehos-telemetry-collector.ehos-system.svc.cluster.local:4318"
      }

      settings = %{settings() | telemetry: collector}
      contents = Environment.contents("production", settings, settings.quota, settings.limits)

      assert [policy] =
               for(
                 %{"kind" => "NetworkPolicy", "metadata" => %{"name" => "ehos-allow-telemetry"}} =
                   policy <- contents,
                 do: policy
               )

      assert policy["spec"] == %{
               "podSelector" => %{},
               "policyTypes" => ["Egress"],
               "egress" => [
                 %{
                   "to" => [
                     %{
                       "namespaceSelector" => %{
                         "matchLabels" => %{"kubernetes.io/metadata.name" => "ehos-system"}
                       },
                       "podSelector" => %{
                         "matchLabels" => %{
                           "app.kubernetes.io/component" => "telemetry-collector"
                         }
                       }
                     }
                   ],
                   "ports" => [%{"port" => 4318, "protocol" => "TCP"}]
                 }
               ]
             }
    end
  end

  describe "settings" do
    # D-143 (#1039): the classes a workload's pods run as, which a chart before it gives none of.
    test "read the PriorityClasses of production and ephemeral workloads" do
      read = fn classes ->
        @settings_json
        |> Jason.decode!()
        |> then(&if(classes == :none, do: &1, else: Map.put(&1, "priorityClasses", classes)))
        |> Jason.encode!()
        |> Environment.settings({"ehos-system", "ehos-operator"}, "role", @image)
      end

      assert {:ok, %Environment{priority: %{production: "p", ephemeral: "e"}} = settings} =
               read.(%{"production" => "p", "ephemeral" => "e"})

      assert Environment.priority(settings, :production) == %{"priorityClassName" => "p"}
      assert Environment.priority(settings, nil) == %{}
      assert {:ok, %Environment{priority: nil} = old} = read.(:none)
      assert Environment.priority(old, :ephemeral) == %{}

      for classes <- [%{"production" => "p"}, %{"production" => "", "ephemeral" => "e"}] do
        assert {:error, "the environment settings' priorityClasses is not an object" <> _} =
                 read.(classes)
      end
    end

    # D-155 (#1250): the company's domains a person may map an entry to, none from a chart before
    # the value.
    test "read the allowed domains, none when the chart gives none" do
      read = fn domains ->
        @settings_json
        |> Jason.decode!()
        |> then(&if(domains == :none, do: &1, else: Map.put(&1, "domains", domains)))
        |> Jason.encode!()
        |> Environment.settings({"ehos-system", "ehos-operator"}, "role", @image)
      end

      assert {:ok, %Environment{allowed_domains: ["client.example"]}} =
               read.(%{"allowed" => ["client.example"]})

      assert {:ok, %Environment{allowed_domains: []}} = read.(:none)

      assert read.(%{"allowed" => ["Client.example"]}) ==
               {:error, "the environment settings' domains.allowed is not a list of DNS names"}

      assert read.(%{"allowed" => "client.example"}) ==
               {:error, "the environment settings' domains is not an object with a list allowed"}
    end

    # #1013's review: a ceiling leaving a key out holds it at the quota's value, so the operator
    # bounds every key the quota does whatever the chart sent, and refuses a quota above it.
    test "fill environments.ceiling with the quota's keys, and refuse a quota above it" do
      read = fn ceiling ->
        @settings_json
        |> Jason.decode!()
        |> Map.put("quota", %{"pods" => "20", "requests.memory" => "4Gi"})
        |> Map.put("ceiling", ceiling)
        |> Jason.encode!()
        |> Environment.settings({"ehos-system", "ehos-operator"}, "role", @image)
      end

      assert {:ok, %Environment{ceiling: %{"pods" => "20", "requests.memory" => "16Gi"}}} =
               read.(%{"requests.memory" => "16Gi"})

      assert read.(%{"requests.memory" => "2Gi"}) ==
               {:error,
                "the environment settings' quota: requests.memory is more than the ceiling's 2Gi"}

      # #1013's second review: a key only the ceiling names reaches every production namespace, so
      # the limits must give a default for it.
      assert {:error, "the environment settings' limits: give no default for limits.cpu" <> _} =
               read.(%{"limits.cpu" => "4"})

      assert read.([]) ==
               {:error, "the environment settings' ceiling: is not an object"}

      # A production spec cannot raise a key the chart's ceiling left out above the quota's.
      {:ok, settings} = read.(%{"requests.memory" => "16Gi"})

      assert {:ok, %{"pods" => "20"}, _limits, %{held: [_held]}} =
               Environment.resources(
                 %{"type" => "production", "quota" => %{"pods" => "100000"}},
                 settings
               )

      # #1013's second review: an ephemeral spec whose quota is null is the chart's ephemeral one,
      # as the governance plane counts it, not the whole ceiling.
      assert {:ok, %{"pods" => "6"}, _limits, _applied} =
               Environment.resources(%{"type" => "ephemeral", "quota" => nil}, settings)

      # #1013's review: a key only the ceiling names bounds a production namespace too.
      {:ok, settings} = read.(%{"services.loadbalancers" => "0"})

      assert {:ok, %{"services.loadbalancers" => "0"}, _limits, _applied} =
               Environment.resources(%{"type" => "production"}, settings)
    end

    test "read the log collector, and none when the chart names none (D-93)" do
      assert settings().telemetry == nil

      collector = %{
        "namespace" => "ehos-system",
        "podLabels" => %{"app.kubernetes.io/component" => "telemetry-collector"},
        "ports" => [%{"port" => 4318, "protocol" => "TCP"}],
        "endpoint" => "http://ehos-telemetry-collector.ehos-system.svc.cluster.local:4318",
        "traces" => false,
        "collectorPodLabels" => %{"ehos.empowered.house/log-collector" => "true"}
      }

      read = fn telemetry ->
        @settings_json
        |> Jason.decode!()
        |> Map.put("telemetry", telemetry)
        |> Jason.encode!()
        |> Environment.settings({"ehos-system", "ehos-operator"}, "role", @image)
      end

      assert {:ok, %Environment{telemetry: ^collector}} = read.(collector)
      assert {:ok, %Environment{telemetry: nil}} = read.(nil)

      assert read.(Map.put(collector, "endpoint", "collector:4318")) ==
               {:error,
                "the environment settings' telemetry.endpoint is missing or not an http or https URL"}

      assert read.(Map.delete(collector, "ports")) ==
               {:error, "the environment settings' telemetry.ports is missing or not a list"}

      assert read.(Map.delete(collector, "traces")) ==
               {:error,
                "the environment settings' telemetry.traces is missing or not true or false"}

      assert read.(Map.delete(collector, "collectorPodLabels")) ==
               {:error,
                "the environment settings' telemetry.collectorPodLabels is missing or not an object"}
    end

    test "read the server for events, and none when the chart names none (D-206)" do
      assert settings().events == nil

      server = %{
        "namespace" => "ehos-system",
        "podLabels" => %{"app.kubernetes.io/component" => "nats"},
        "ports" => [%{"port" => 4222, "protocol" => "TCP"}]
      }

      read = fn events ->
        @settings_json
        |> Jason.decode!()
        |> Map.put("events", events)
        |> Jason.encode!()
        |> Environment.settings({"ehos-system", "ehos-operator"}, "role", @image)
      end

      assert {:ok, %Environment{events: ^server}} = read.(server)
      assert {:ok, %Environment{events: nil}} = read.(nil)

      assert read.(Map.delete(server, "podLabels")) ==
               {:error, "the environment settings' events.podLabels is missing or not an object"}
    end

    test "are read from the chart's JSON" do
      settings = settings()

      assert settings.service_account == {"ehos-system", "ehos-operator"}
      assert settings.namespace_role == "ehos-operator-namespace"
      assert settings.quota == %{"pods" => "20", "requests.cpu" => "2"}
      assert settings.dns["namespace"] == "kube-system"
      assert settings.domain == "ehos.localhost"
      assert settings.issuer == "https://ehos.localhost"
      assert settings.ingress == %{"className" => "", "annotations" => %{}, "tls" => false}
      assert settings.ehos_ca
      assert settings.pull_credential == nil
      assert settings.sign_in_limits == %{absolute: 43_200, idle: 3_600}
      assert settings.tmp_size_limit == "512Mi"
      # D-116: eight hours from a chart that says nothing.
      assert settings.data_session_max_ttl == 28_800
      # D-170: no database outside the installation from a chart before the list.
      assert settings.external_resources == %{}
    end

    # D-170: the operator takes a resource's provider and where it is from the chart alone.
    test "read the databases outside the installation by name, and refuse a wrong entry" do
      base = Jason.decode!(@settings_json)
      read = &Environment.settings(Jason.encode!(&1), {"ns", "sa"}, "role", @image)

      entry = %{
        "name" => "billing",
        "version" => 17,
        "host" => "billing-db.example.com",
        "port" => 5432,
        "database" => "apps",
        "addressRanges" => ["10.20.0.0/24"],
        "managingRoleSecret" => "billing-managing-role",
        "administratorRole" => ""
      }

      assert {:ok, %{external_resources: external}} =
               read.(Map.put(base, "externalResources", [entry]))

      assert external == %{
               "billing" => %{
                 version: 17,
                 host: "billing-db.example.com",
                 port: 5432,
                 database: "apps",
                 address_ranges: ["10.20.0.0/24"],
                 managing_role_secret: "billing-managing-role",
                 administrator_role: nil,
                 gone: false,
                 channel_binding: :require
               }
             }

      # D-240: an entry lowers the binding of its logins; a chart before it requires it.
      for {value, binding} <- [{"prefer", :prefer}, {"disable", :disable}, {"require", :require}] do
        assert {:ok, %{external_resources: %{"billing" => %{channel_binding: ^binding}}}} =
                 read.(
                   Map.put(base, "externalResources", [Map.put(entry, "channelBinding", value)])
                 )
      end

      # D-192: the administrator marks a database gone for good.
      assert {:ok, %{external_resources: %{"billing" => %{gone: true}}}} =
               read.(Map.put(base, "externalResources", [Map.put(entry, "gone", true)]))

      assert {:ok, %{external_resources: %{"billing" => %{gone: false}}}} =
               read.(Map.put(base, "externalResources", [Map.put(entry, "gone", nil)]))

      assert {:ok,
              %{external_resources: %{"billing" => %{administrator_role: "alice@example.com"}}}} =
               read.(
                 Map.put(base, "externalResources", [
                   Map.put(entry, "administratorRole", "alice@example.com")
                 ])
               )

      for {list, message} <- [
            {[entry, entry], "externalResources lists billing twice"},
            {[Map.delete(entry, "host")], "externalResources has an entry that lacks"},
            {[Map.put(entry, "addressRanges", [])], "externalResources has an entry that lacks"},
            {[Map.put(entry, "port", 0)], "externalResources has an entry that lacks"},
            {[Map.put(entry, "gone", "yes")], "externalResources has an entry that lacks"},
            {[Map.put(entry, "channelBinding", "allow")], "channelBinding included"},
            {[Map.put(entry, "channelBinding", true)], "channelBinding included"},
            {%{}, "externalResources is not a list"}
          ] do
        assert {:error, reason} = read.(Map.put(base, "externalResources", list))
        assert reason =~ message
      end
    end

    # D-170: what a pod of EHOS's image in ehos-data pulls with, as the keeper does.
    test "read the pull credentials of ehos-data, none from a chart before them" do
      base = Jason.decode!(@settings_json)
      read = &Environment.settings(Jason.encode!(&1), {"ns", "sa"}, "role", @image)

      assert {:ok, %{data_pull_secrets: []}} = read.(base)

      assert {:ok, %{data_pull_secrets: ["ehos-pull-credential"]}} =
               read.(Map.put(base, "dataPullSecrets", ["ehos-pull-credential"]))

      for wrong <- [[""], "ehos-pull-credential", [1]] do
        assert {:error, reason} = read.(Map.put(base, "dataPullSecrets", wrong))
        assert reason =~ "dataPullSecrets is not a list of names"
      end
    end

    test "read the longest a database session lasts, and refuse one above eight hours" do
      base = Jason.decode!(@settings_json)
      read = &Environment.settings(Jason.encode!(&1), {"ns", "sa"}, "role", @image)

      assert {:ok, %{data_session_max_ttl: 7_200}} =
               read.(Map.put(base, "dataSessionMaxTtl", 7_200))

      for ttl <- [0, 28_801, "8h"] do
        assert {:error, reason} = read.(Map.put(base, "dataSessionMaxTtl", ttl))
        assert reason =~ "dataSessionMaxTtl is not a number of seconds from 1 to 28800"
      end
    end

    test "are refused, saying why, when a key is missing or of the wrong kind" do
      base = Jason.decode!(@settings_json)

      for {change, message} <- [
            {&Map.delete(&1, "quota"), "have no quota"},
            {&Map.delete(&1, "ephemeral"), "have no ephemeral"},
            {&put_in(&1, ["ephemeral", "quota", "pods"], "30"),
             "ephemeral.quota: pods is more than the ceiling's 20"},
            {&put_in(&1, ["ephemeral", "ceiling", "pods"], "many"),
             "ephemeral.ceiling: pods is not a quantity"},
            {&put_in(&1, ["ephemeral", "limits"], [%{"type" => "Pod"}]),
             "ephemeral.limits: holds items of type Container only"},
            {&Map.put(&1, "limits", %{}), "limits is not a list"},
            {&Map.delete(&1, "dns"), "have no dns"},
            {&put_in(&1, ["ingressController", "ports"], 8443),
             "ingressController.ports is missing or not a list"},
            {&update_in(&1, ["dns"], fn dns -> Map.delete(dns, "namespace") end),
             "dns.namespace is missing or not a string"},
            {&Map.delete(&1, "databaseRoles"), "have no databaseRoles"},
            {&put_in(&1, ["databaseRoles", "ownerConnectionLimit"], 0),
             "databaseRoles.ownerConnectionLimit is not a positive integer"},
            {&Map.put(&1, "domain", "EHOS.localhost"), "domain is not a lowercase DNS name"},
            {&Map.put(&1, "domain", "ehos.localhost/x"), "domain is not a lowercase DNS name"},
            {&Map.put(&1, "issuer", "ftp://ehos.localhost"),
             "issuer is not an https or http URL"},
            {&Map.put(&1, "issuer", "https:ehos.localhost"),
             "issuer is not an https or http URL"},
            {&Map.put(&1, "issuer", "https://"), "issuer is not an https or http URL"},
            {&Map.delete(&1, "ingress"), "have no ingress"},
            {&put_in(&1, ["ingress", "annotations"], %{"a" => 1}),
             "ingress.annotations is missing or not a map of strings"},
            {&put_in(&1, ["ingress", "tls"], "yes"),
             "ingress.tls is missing or not true or false"},
            {&Map.put(&1, "ehosCa", "true"), "ehosCa is not true or false"},
            {&Map.delete(&1, "signIn"), "have no signIn"},
            {&put_in(&1, ["signIn", "idle"], "3600"),
             "signIn.idle is missing or not a positive integer"},
            {&put_in(&1, ["signIn", "absolute"], 0),
             "signIn.absolute is missing or not a positive integer"},
            {&put_in(&1, ["signIn", "idle"], 86_400),
             "signIn.idle (86400) is longer than its absolute (43200)"},
            {&Map.delete(&1, "tmpSizeLimit"), "have no tmpSizeLimit"},
            {&Map.put(&1, "tmpSizeLimit", 536_870_912),
             "tmpSizeLimit is not a quantity of bytes, such as 512Mi"},
            {&Map.put(&1, "tmpSizeLimit", "lots"),
             "tmpSizeLimit is not a quantity of bytes, such as 512Mi"},
            {&Map.put(&1, "tmpSizeLimit", "500m"),
             "tmpSizeLimit is not a quantity of bytes, such as 512Mi"}
          ] do
        json = base |> change.() |> Jason.encode!()
        assert {:error, reason} = Environment.settings(json, {"ns", "sa"}, "role", @image)
        assert reason =~ message
      end

      assert Environment.settings("[]", {"ns", "sa"}, "role", @image) ==
               {:error, "the environment settings are not a JSON object"}

      assert Environment.settings("{", {"ns", "sa"}, "role", @image) ==
               {:error, "the environment settings are not a JSON object"}
    end

    test "are read from the operator pod's environment, which must name all five variables" do
      env = %{
        "EHOS_ENVIRONMENT_SETTINGS" => @settings_json,
        "EHOS_OPERATOR_SERVICE_ACCOUNT" => "ehos-operator",
        "EHOS_NAMESPACE_ROLE" => "ehos-operator-namespace",
        "BONNY_POD_NAMESPACE" => "ehos-system",
        "EHOS_IMAGE" => @image
      }

      assert {:ok, settings} = Environment.from_env(env)
      assert settings.service_account == {"ehos-system", "ehos-operator"}
      assert settings.image == @image
      assert {settings.owner_connection_limit, settings.runtime_connection_limit} == {5, 20}
      assert settings.pull_credential == nil

      # D-55: the chart names the mounted pull credential only when the installation has one.
      path = "/etc/ehos/pull/.dockerconfigjson"

      assert {:ok, %{pull_credential: ^path}} =
               Environment.from_env(Map.put(env, "EHOS_PULL_CREDENTIAL_FILE", path))

      assert {:ok, %{pull_credential: nil}} =
               Environment.from_env(Map.put(env, "EHOS_PULL_CREDENTIAL_FILE", ""))

      assert {:error, message} =
               Environment.from_env(Map.drop(env, ["EHOS_NAMESPACE_ROLE", "BONNY_POD_NAMESPACE"]))

      assert message =~ "lacks EHOS_NAMESPACE_ROLE, BONNY_POD_NAMESPACE"

      assert Environment.from_env(Map.put(env, "EHOS_OPERATOR_SERVICE_ACCOUNT", "")) ==
               {:error, "the operator's environment lacks EHOS_OPERATOR_SERVICE_ACCOUNT"}
    end
  end

  describe "the pull credential" do
    test "is copied into the namespace as ehos-pull, a dockerconfigjson Secret, labelled as the operator's" do
      document = ~s({"auths":{"ghcr.io":{"auth":"dXNlcjp0b2tlbg=="}}})
      secret = Environment.pull_secret("production", document)

      assert secret["type"] == "kubernetes.io/dockerconfigjson"
      assert secret["metadata"]["name"] == Environment.pull_secret_name()
      assert secret["metadata"]["namespace"] == "ehos-env-production"
      assert labels(secret)["app.kubernetes.io/managed-by"] == "ehos-operator"
      assert Base.decode64!(secret["data"][".dockerconfigjson"]) == document
    end
  end

  defp same_namespace_selector do
    %{
      "matchExpressions" => [
        %{"key" => "ehos.empowered.house/kind", "operator" => "NotIn", "values" => ["service"]}
      ]
    }
  end
end
