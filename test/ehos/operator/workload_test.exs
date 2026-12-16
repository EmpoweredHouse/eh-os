defmodule Ehos.Operator.WorkloadTest do
  # D-55, D-56: what the operator builds from a deployment's spec: the workload pinned to its
  # digest, given exactly its variables, a Service per entry, a route per public one, and the rule
  # admitting the ingress controller to those.
  use ExUnit.Case, async: true

  alias Ehos.Operator.{Binding, Workload}

  @moduletag evidence: "D-56"

  doctest Workload

  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  # The uids of an environment's namespace, and of one made again under its name (D-117).
  @uid "6c1f0e3a-0000-4000-8000-000000000000"
  @other_uid "9d2e1f4b-0000-4000-8000-000000000000"
  # The uid of the instance's Cluster, which the grants Job's name carries (#1536).
  @instance_uid "5e55105e-0000-4000-8000-000000000000"

  defp settings(changes \\ %{}), do: Map.merge(Ehos.OperatorSettings.environment(), changes)

  defp spec(changes) do
    Map.merge(
      %{
        "application" => "ledger",
        "environment" => "production",
        "image" => @image,
        "serves" => [
          %{"name" => "web", "port" => 4000, "public" => true},
          %{"name" => "api", "port" => 4002, "public" => false}
        ],
        "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"},
        "migrate" => ["/app/bin/migrate"],
        "data" => %{"resource" => "shared", "schema" => "ehos_ledger_production"}
      },
      changes
    )
  end

  defp workload!(changes \\ %{}) do
    {:ok, workload} = Workload.from_deployment(%{"spec" => spec(changes)})
    workload
  end

  defp deployment(changes \\ %{}, settings \\ settings()),
    do: Workload.deployment(workload!(changes), settings)

  defp pod(deployment), do: deployment["spec"]["template"]["spec"]
  defp container(deployment), do: hd(pod(deployment)["containers"])
  defp migration(deployment), do: hd(pod(deployment)["initContainers"])

  defp variables(container) do
    Map.new(container["env"], fn
      %{"name" => name, "value" => value} -> {name, value}
      %{"name" => name, "valueFrom" => %{"secretKeyRef" => ref}} -> {name, {:secret, ref}}
    end)
  end

  setup {Ehos.SettingsStubs, :real}

  describe "a utility service (D-175, #1599)" do
    @describetag evidence: "D-175"

    defp service(changes \\ %{}) do
      Map.merge(
        %{
          "kind" => "service",
          "application" => "invoice-pdf",
          "serves" => [%{"name" => "http", "port" => 8080, "public" => false}],
          "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"},
          "migrate" => nil,
          "data" => nil
        },
        changes
      )
    end

    defp spec_of(changes), do: changes |> spec() |> Map.reject(fn {_k, v} -> is_nil(v) end)

    test "has its pods marked as a utility service's, outside the selector" do
      {:ok, workload} = Workload.from_deployment(%{"spec" => spec_of(service())})
      assert workload.kind == :service

      deployment = Workload.deployment(workload, settings())
      labels = deployment["spec"]["template"]["metadata"]["labels"]

      assert labels["ehos.empowered.house/kind"] == "service"

      refute Map.has_key?(
               deployment["spec"]["selector"]["matchLabels"],
               "ehos.empowered.house/kind"
             )
    end

    # An application's pods are as they were, so a release that adds the label rolls none.
    test "leaves an application's pods without the label" do
      assert workload!().kind == :application

      refute Map.has_key?(
               deployment()["spec"]["template"]["metadata"]["labels"],
               "ehos.empowered.house/kind"
             )

      assert workload!(%{"kind" => "application"}).kind == :application
    end

    test "is given the collector's endpoint, as any workload is" do
      collector = %{
        "namespace" => "ehos-system",
        "podLabels" => %{},
        "ports" => [],
        "endpoint" => "http://ehos-telemetry-collector.ehos-system.svc.cluster.local:4318",
        "traces" => true
      }

      {:ok, workload} = Workload.from_deployment(%{"spec" => spec_of(service())})
      deployment = Workload.deployment(workload, settings(%{telemetry: collector}))

      assert variables(container(deployment))["OTEL_EXPORTER_OTLP_ENDPOINT"] ==
               collector["endpoint"]
    end

    test "refuses a kind it does not know" do
      assert {:error, "InvalidSpec", _message} =
               Workload.from_deployment(%{"spec" => spec(%{"kind" => "job"})})
    end
  end

  # D-175: what a service agreement that holds gives each side: the application the service's
  # address, the service a rule admitting the application's pods.
  describe "a service agreement (D-175)" do
    @describetag evidence: "D-175"

    defp calling(calls), do: %{"services" => ["invoice-pdf", "stamps"], "calls" => calls}

    defp service_with(callers),
      do:
        %{"callers" => callers}
        |> service()
        |> spec_of()

    test "gives the application each service's address, to the serving container alone" do
      deployment =
        deployment(
          calling([
            %{"service" => "invoice-pdf", "entry" => "http", "port" => 8080},
            %{"service" => "stamps", "entry" => "web", "port" => 4000}
          ])
        )

      assert %{
               "EHOS_SERVICE_INVOICE_PDF_URL" =>
                 "http://invoice-pdf-http.ehos-env-production.svc:8080",
               "EHOS_SERVICE_STAMPS_URL" => "http://stamps.ehos-env-production.svc:8080"
             } = variables(container(deployment))

      refute Map.has_key?(variables(migration(deployment)), "EHOS_SERVICE_STAMPS_URL")
    end

    # #1693: the entry's own port is not in the address, so a caller's pods do not change when the
    # service moves the entry.
    test "gives the same address whatever port the service's entry is on" do
      call = %{"service" => "invoice-pdf", "entry" => "http", "port" => 8080}
      before = deployment(calling([call]))
      moved = deployment(calling([Map.put(call, "port", 9090)]))

      assert moved["spec"]["template"] == before["spec"]["template"]
    end

    test "gives an application that calls none no address" do
      refute Enum.any?(
               Map.keys(variables(container(deployment(%{"services" => ["invoice-pdf"]})))),
               &String.starts_with?(&1, "EHOS_SERVICE_")
             )
    end

    test "admits the callers' workload pods to the service's ports, naming no namespace" do
      {:ok, workload} = Workload.from_deployment(%{"spec" => service_with(["office", "payroll"])})

      assert Workload.callers_policy(workload) == %{
               "apiVersion" => "networking.k8s.io/v1",
               "kind" => "NetworkPolicy",
               "metadata" => %{
                 "name" => "ehos-callers-invoice-pdf",
                 "namespace" => "ehos-env-production",
                 "labels" => Workload.labels(workload)
               },
               "spec" => %{
                 "podSelector" => %{"matchLabels" => Workload.selector(workload)},
                 "policyTypes" => ["Ingress"],
                 "ingress" => [
                   %{
                     "from" => [
                       %{
                         "podSelector" => %{
                           "matchLabels" => %{"app.kubernetes.io/component" => "workload"},
                           "matchExpressions" => [
                             %{
                               "key" => "ehos.empowered.house/application",
                               "operator" => "In",
                               "values" => ["office", "payroll"]
                             }
                           ]
                         }
                       }
                     ],
                     # #1613: by the entry's name, which each pod resolves, so a rollout that
                     # moves the entry's port admits callers to the old pods and the new.
                     "ports" => [%{"port" => "http", "protocol" => "TCP"}]
                   }
                 ]
               }
             }
    end

    test "has no rule for a service with no caller, nor for an application" do
      {:ok, alone} = Workload.from_deployment(%{"spec" => spec_of(service())})
      assert Workload.callers_policy(alone) == nil
      assert Workload.callers_policy(workload!()) == nil
    end

    test "is refused where the spec puts it on the wrong side, or names a workload twice" do
      call = %{"service" => "invoice-pdf", "entry" => "http", "port" => 8080}

      for spec <- [
            service() |> Map.merge(calling([call])) |> spec_of(),
            spec(%{"callers" => ["office"]}),
            service_with(["invoice-pdf"]),
            service_with(["office", "office"]),
            spec(calling([call, call])),
            spec(calling([Map.put(call, "port", 80)])),
            spec(calling([Map.put(call, "service", "Invoice")]))
          ] do
        assert {:error, "InvalidSpec", _message} = Workload.from_deployment(%{"spec" => spec})
      end
    end
  end

  describe "the log collector (D-93)" do
    test "is where every container sends logs over OTLP/HTTP, and traces only when they go on" do
      collector = %{
        "namespace" => "ehos-system",
        "podLabels" => %{},
        "ports" => [],
        "endpoint" => "http://ehos-telemetry-collector.ehos-system.svc.cluster.local:4318",
        "traces" => false
      }

      deployment = deployment(%{}, settings(%{telemetry: collector}))

      for container <- [container(deployment), migration(deployment)] do
        assert Map.take(variables(container), [
                 "OTEL_EXPORTER_OTLP_ENDPOINT",
                 "OTEL_EXPORTER_OTLP_PROTOCOL",
                 "OTEL_METRICS_EXPORTER",
                 "OTEL_TRACES_EXPORTER"
               ]) == %{
                 "OTEL_EXPORTER_OTLP_ENDPOINT" =>
                   "http://ehos-telemetry-collector.ehos-system.svc.cluster.local:4318",
                 "OTEL_EXPORTER_OTLP_PROTOCOL" => "http/protobuf",
                 "OTEL_METRICS_EXPORTER" => "none",
                 "OTEL_TRACES_EXPORTER" => "none"
               }
      end

      traced = deployment(%{}, settings(%{telemetry: %{collector | "traces" => true}}))
      refute Map.has_key?(variables(container(traced)), "OTEL_TRACES_EXPORTER")

      refute Map.has_key?(variables(container(deployment())), "OTEL_EXPORTER_OTLP_ENDPOINT")
    end

    # #454, D-65: by its image, which changes only when the pods roll anyway.
    test "attributes the pods to the image they run, which is not in the selector" do
      labels = deployment()["spec"]["template"]["metadata"]["labels"]
      assert labels["ehos.empowered.house/image"] == String.duplicate("a", 32)

      refute Map.has_key?(
               deployment()["spec"]["selector"]["matchLabels"],
               "ehos.empowered.house/image"
             )
    end

    test "names no deployment id on the pods, so a deployment of the same image rolls nothing" do
      same = deployment(%{"deployment" => "0f8b6a1e-7c55-4bb6-9d0a-3c2f1e9a8b77"})
      assert same["spec"]["template"] == deployment()["spec"]["template"]
    end
  end

  describe "the variables (D-56)" do
    test "are exactly D-56's and D-221's mark, the secret ones from Secrets, for a workload with a database" do
      assert variables(container(deployment())) == %{
               "EHOS_APPLICATION" => "ledger",
               "EHOS_ENVIRONMENT" => "production",
               "EHOS_ISSUER" => "https://ehos.localhost",
               "EHOS_AUDIENCE" => "ledger/production",
               "EHOS_CA_FILE" => "/etc/ehos/ca/ca.crt",
               "EHOS_SEED_RUN" => "false",
               "EHOS_SIGN_IN_ABSOLUTE" => "43200",
               "EHOS_SIGN_IN_IDLE" => "3600",
               "PHX_HOST" => "ledger.production.ehos.localhost",
               "PHX_SERVER" => "true",
               "SECRET_KEY_BASE" =>
                 {:secret, %{"name" => "ehos-secret-key-base-ledger", "key" => "secret_key_base"}},
               "DATABASE_URL" =>
                 {:secret, %{"name" => "ehos-role-ehos-ledger-production-app", "key" => "uri"}},
               "DATABASE_SCHEMA" => "ehos_ledger_production",
               "DATABASE_CA_CERT_FILE" => "/etc/ehos/data-ca/ca.crt",
               "DATABASE_CHANNEL_BINDING" => "require",
               "POOL_SIZE" => "8"
             }
    end

    # D-240: a data instance requires binding; an entry outside the installation gives its own.
    test "give the serving container and the migration the database's channel binding" do
      assert variables(migration(deployment()))["DATABASE_CHANNEL_BINDING"] == "require"

      for binding <- [:require, :prefer, :disable] do
        entry = %{
          version: 17,
          host: "shared-db.example.com",
          port: 5432,
          database: "apps",
          address_ranges: ["10.20.0.0/24"],
          managing_role_secret: "shared-managing-role",
          administrator_role: nil,
          gone: false,
          channel_binding: binding
        }

        deployment = deployment(%{}, settings(%{external_resources: %{"shared" => entry}}))
        value = Atom.to_string(binding)

        assert variables(container(deployment))["DATABASE_CHANNEL_BINDING"] == value
        assert variables(migration(deployment))["DATABASE_CHANNEL_BINDING"] == value
      end
    end

    # D-120, #648: two copies during a rollout fit the runtime role's limit.
    test "give the serving container a pool that fits two copies in the runtime role's limit" do
      for {limit, pool} <- [{20, "8"}, {30, "13"}, {6, "1"}, {2, "1"}] do
        deployment = deployment(%{}, settings(%{runtime_connection_limit: limit}))
        assert variables(container(deployment))["POOL_SIZE"] == pool
      end
    end

    # A seed is the application's own command, which may start the whole application.
    test "give the migration and the seed a pool that fits the owner's limit" do
      deployment =
        deployment(
          %{"seed" => %{"command" => ["/app/bin/seed"]}},
          settings(%{owner_connection_limit: 5})
        )

      seed = Enum.find(pod(deployment)["initContainers"], &(&1["name"] == "seed"))
      assert variables(migration(deployment))["POOL_SIZE"] == "3"
      assert variables(seed)["POOL_SIZE"] == "3"

      for {limit, pool} <- [{10, "8"}, {3, "1"}, {1, "1"}] do
        deployment = deployment(%{}, settings(%{owner_connection_limit: limit}))
        assert variables(migration(deployment))["POOL_SIZE"] == pool
      end
    end

    # The secret is sized for the runtime role; the owner's containers keep the owner's pool.
    test "give the serving container a declared pool_size secret, and the owner's the owner's pool" do
      deployment =
        deployment(%{
          "secrets" => [secret("pool_size", 1)],
          "seed" => %{"command" => ["/app/bin/seed"]}
        })

      pool_sizes = fn container -> Enum.filter(container["env"], &(&1["name"] == "POOL_SIZE")) end
      seed = Enum.find(pod(deployment)["initContainers"], &(&1["name"] == "seed"))

      assert [%{"valueFrom" => %{"secretKeyRef" => _}}] = pool_sizes.(container(deployment))

      for owner <- [migration(deployment), seed],
          do: assert([%{"value" => "3"}] = pool_sizes.(owner))
    end

    test "give the migration the owner's DATABASE_URL and the serving container the runtime role's" do
      deployment = deployment()

      assert {:secret, %{"name" => "ehos-role-ehos-ledger-production-owner"}} =
               variables(migration(deployment))["DATABASE_URL"]

      assert {:secret, %{"name" => "ehos-role-ehos-ledger-production-app"}} =
               variables(container(deployment))["DATABASE_URL"]

      # Otherwise the same, but for the pool its role's limit gives (D-120), and the session key and
      # the endpoint's switch, which the migration is not given (#576).
      serving_only = ["DATABASE_URL", "POOL_SIZE", "SECRET_KEY_BASE", "PHX_SERVER"]

      assert Map.drop(variables(migration(deployment)), serving_only) ==
               Map.drop(variables(container(deployment)), serving_only)

      refute Map.has_key?(variables(migration(deployment)), "PHX_SERVER")
    end

    # #576: a migration or a seed that writes its environment to the logs writes no secret of the
    # application's. The configuration phx.new writes needs some SECRET_KEY_BASE at boot, so they
    # get a fixed text, the same for every application, read from no Secret.
    test "give the migration and the seed neither the session key nor a declared secret" do
      smtp = %{
        "name" => "smtp_password",
        "path" => "environments/production/ledger/smtp_password",
        "version" => 1,
        "pinned" => false
      }

      deployment =
        deployment(%{
          "seed" => %{"command" => ["/app/bin/seed"], "profile" => "demo"},
          "secrets" => [smtp]
        })

      assert [migrate, seed] = pod(deployment)["initContainers"]

      for init <- [migrate, seed] do
        variables = variables(init)

        refute Map.has_key?(variables, "SMTP_PASSWORD"), init["name"]
        assert "not-a-key-" <> _ = variables["SECRET_KEY_BASE"]

        # From no Secret but its own database role's.
        assert [{:secret, %{"name" => "ehos-role-ehos-ledger-production-owner"}}] =
                 for({_name, {:secret, _ref} = ref} <- variables, do: ref)
      end

      assert variables(seed)["EHOS_SEED_PROFILE"] == "demo"
      assert variables(seed)["EHOS_SEED_RUN"] == "true"
      assert variables(migrate)["SECRET_KEY_BASE"] == variables(seed)["SECRET_KEY_BASE"]

      assert {:secret, %{"name" => "ehos-secret-key-base-ledger"}} =
               variables(container(deployment))["SECRET_KEY_BASE"]

      assert {:secret, %{"key" => "SMTP_PASSWORD"}} =
               variables(container(deployment))["SMTP_PASSWORD"]
    end

    test "name no database for a workload that needs none, and no migration runs" do
      deployment = deployment(%{"data" => nil, "migrate" => nil})

      refute Enum.any?(
               Map.keys(variables(container(deployment))),
               &String.starts_with?(&1, "DATABASE_")
             )

      assert pod(deployment)["initContainers"] == []
      refute Enum.any?(pod(deployment)["volumes"], &(&1["name"] == "data-ca"))
    end

    # D-113: the installation's limits, so an application's session ends when EHOS's does.
    test "give the installation's sign-in limits, in seconds" do
      limits = %{absolute: 30 * 86_400, idle: 14 * 86_400}
      variables = variables(container(deployment(%{}, settings(%{sign_in_limits: limits}))))

      assert variables["EHOS_SIGN_IN_ABSOLUTE"] == "2592000"
      assert variables["EHOS_SIGN_IN_IDLE"] == "1209600"
    end

    # #586: every container of the pod writes to a scratch volume on the node's disk, at most the
    # installation's size; the chart's 512Mi unless it says otherwise. #576: the migration and the
    # seed share one of their own, so nothing they leave in /tmp is what the serving container,
    # which holds the secrets, finds there.
    test "mount a /tmp of at most the installation's size, the serving container's its own" do
      assert %{"name" => "tmp", "emptyDir" => %{"sizeLimit" => "512Mi"}} in pod(deployment())[
               "volumes"
             ]

      pod =
        pod(
          deployment(
            %{"seed" => %{"command" => ["/app/bin/seed"]}},
            settings(%{tmp_size_limit: "1Gi"})
          )
        )

      assert %{"name" => "tmp", "emptyDir" => %{"sizeLimit" => "1Gi"}} in pod["volumes"]
      assert %{"name" => "init-tmp", "emptyDir" => %{"sizeLimit" => "1Gi"}} in pod["volumes"]
      assert Enum.map(pod["initContainers"], & &1["name"]) == ["migrate", "seed"]

      for container <- pod["initContainers"] do
        assert [%{"name" => "init-tmp"}] =
                 Enum.filter(container["volumeMounts"], &(&1["mountPath"] == "/tmp"))
      end

      assert [%{"name" => "tmp"}] =
               Enum.filter(
                 container(%{"spec" => %{"template" => %{"spec" => pod}}})["volumeMounts"],
                 &(&1["mountPath"] == "/tmp")
               )

      # A workload with neither runs no init container, and has no volume for them.
      refute Enum.any?(
               pod(deployment(%{"data" => nil, "migrate" => nil}))["volumes"],
               &(&1["name"] == "init-tmp")
             )
    end

    test "name no EHOS_CA_FILE when the installation's CA is not its own, and mount none" do
      deployment = deployment(%{}, settings(%{ehos_ca: false}))

      refute Map.has_key?(variables(container(deployment)), "EHOS_CA_FILE")
      refute Enum.any?(pod(deployment)["volumes"], &(&1["name"] == "ehos-ca"))
    end

    test "name no PHX_HOST without a public entry, and another public entry's host without web" do
      private = [%{"name" => "web", "port" => 4000, "public" => false}]
      refute Map.has_key?(variables(container(deployment(%{"serves" => private}))), "PHX_HOST")

      api = [%{"name" => "api", "port" => 4002, "public" => true}]

      assert variables(container(deployment(%{"serves" => api})))["PHX_HOST"] ==
               "ledger-api.production.ehos.localhost"
    end

    @tag evidence: "D-81"
    test "give a workload that reads the people its identity and key, and no applications" do
      deployment = deployment(%{"people" => "read"})
      variables = variables(container(deployment))

      assert %{
               "EHOS_CLIENT_ID" => "ledger/production",
               "EHOS_CLIENT_KEY_FILE" => "/etc/ehos/sign-in/client.jwk"
             } = variables

      refute Map.has_key?(variables, "EHOS_SIGN_IN_APPLICATIONS")
      assert Enum.any?(pod(deployment)["volumes"], &(&1["name"] == "sign-in-key"))
      refute Map.has_key?(variables(migration(deployment)), "EHOS_CLIENT_ID")

      # Both: as for sign-in, the applications too.
      both = deployment(%{"people" => "read", "signIn" => %{"applications" => []}})
      assert variables(container(both))["EHOS_SIGN_IN_APPLICATIONS"] == "{}"

      assert Workload.from_deployment(%{"spec" => spec(%{"people" => "write"})}) ==
               {:error, "InvalidSpec", "The deployment's people is not read."}
    end

    @tag evidence: "D-140"
    test "give a workload that sends mail its identity and key, and refuse a mail with no level" do
      for level <- ~w(internal external) do
        deployment = deployment(%{"mail" => %{"level" => level}})

        assert %{"EHOS_CLIENT_ID" => "ledger/production"} = variables(container(deployment))
        assert Enum.any?(pod(deployment)["volumes"], &(&1["name"] == "sign-in-key"))
      end

      for mail <- [%{}, %{"level" => "everyone"}, "internal"] do
        assert Workload.from_deployment(%{"spec" => spec(%{"mail" => mail})}) ==
                 {:error, "InvalidSpec",
                  "The deployment's mail names no level, internal or external."},
               inspect(mail)
      end
    end

    test "name a client and mount its key only for a workload whose spec signs people in (D-68, D-69)" do
      deployment = deployment(%{"signIn" => %{"applications" => []}})

      assert %{
               "EHOS_CLIENT_ID" => "ledger/production",
               "EHOS_CLIENT_KEY_FILE" => "/etc/ehos/sign-in/client.jwk",
               "EHOS_SIGN_IN_APPLICATIONS" => "{}"
             } = variables(container(deployment))

      # The migration signs nobody in, so it has no client key either.
      refute Map.has_key?(variables(migration(deployment)), "EHOS_CLIENT_ID")
      volume = Enum.find(pod(deployment)["volumes"], &(&1["name"] == "sign-in-key"))

      assert volume["secret"] == %{
               "secretName" => "ehos-sign-in-key-ledger",
               "defaultMode" => 0o440,
               "items" => [%{"key" => "client.jwk", "path" => "client.jwk"}]
             }

      assert %{"mountPath" => "/etc/ehos/sign-in", "readOnly" => true} =
               Enum.find(container(deployment)["volumeMounts"], &(&1["name"] == "sign-in-key"))

      refute Enum.any?(migration(deployment)["volumeMounts"], &(&1["name"] == "sign-in-key"))

      # A public web is not a declaration: without signIn, nothing.
      deployment = deployment()
      refute Map.has_key?(variables(container(deployment)), "EHOS_CLIENT_ID")
      refute Map.has_key?(variables(container(deployment)), "EHOS_CLIENT_KEY_FILE")
      refute Map.has_key?(variables(container(deployment)), "EHOS_SIGN_IN_APPLICATIONS")
      refute Enum.any?(pod(deployment)["volumes"], &(&1["name"] == "sign-in-key"))
    end

    @tag evidence: "D-68"
    test "give a workload that signs people in the address of every application its pages call" do
      deployment = deployment(%{"signIn" => %{"applications" => ["tax", "billing"]}})
      variables = variables(container(deployment))

      # Each by the host of its entry web, with no path and no trailing slash, whether it is
      # agreed or even deployed: an address is not a grant. Sorted by name, so a list
      # written in another order is the same value and rolls nothing.
      assert variables["EHOS_SIGN_IN_APPLICATIONS"] ==
               ~s({"billing":"https://billing.production.ehos.localhost",) <>
                 ~s("tax":"https://tax.production.ehos.localhost"})

      reordered = deployment(%{"signIn" => %{"applications" => ["billing", "tax"]}})
      assert variables(container(reordered)) == variables
      refute Map.has_key?(variables(migration(deployment)), "EHOS_SIGN_IN_APPLICATIONS")

      # The installation's domain, as for the workload's own host.
      elsewhere =
        deployment(
          %{"signIn" => %{"applications" => ["tax"]}},
          settings(%{domain: "ehos.example.com"})
        )

      assert variables(container(elsewhere))["EHOS_SIGN_IN_APPLICATIONS"] ==
               ~s({"tax":"https://tax.production.ehos.example.com"})
    end

    # D-68: the operator and the governance plane each build the address that names an
    # application; pages send the one and the client's resources are keyed by the other. Given one
    # domain, they build one string. That the operator's domain is the issuer's host is the chart's:
    # both come from ehos.host, as deploy/charts/ehos/tests/operator_test.yaml pins.
    @tag evidence: "D-68"
    test "name another application as the governance plane does, given the same domain" do
      domain = URI.parse(Ehos.Credentials.issuer()).host

      for {application, environment} <- [{"tax", "production"}, {"a-b", "c-1"}] do
        assert Workload.application_address(application, environment, domain) ==
                 Ehos.Deployments.web_address(application, environment)
      end
    end

    test "refuse a spec that signs people in without a public web, or with a signIn not D-69's" do
      for serves <- [
            [%{"name" => "web", "port" => 4000, "public" => false}],
            [%{"name" => "api", "port" => 4002, "public" => true}]
          ] do
        assert {:error, "InvalidSpec", "The deployment signs people in without a public" <> _} =
                 Workload.from_deployment(%{
                   "spec" => spec(%{"serves" => serves, "signIn" => %{"applications" => []}})
                 })
      end

      for {sign_in, message} <- [
            {%{}, "is not an object holding only applications"},
            {"yes", "is not an object holding only applications"},
            {%{"applications" => [], "other" => true}, "is not an object holding only"},
            {%{"applications" => ["pages", "pages"]}, "names something other than distinct"},
            {%{"applications" => ["Not A Name"]}, "names something other than distinct"},
            {%{"applications" => ["ledger"]}, "names its own application"},
            {%{"applications" => Enum.map(1..17, &"app#{&1}")}, "names more than 16"}
          ] do
        assert {:error, "InvalidSpec", text} =
                 Workload.from_deployment(%{"spec" => spec(%{"signIn" => sign_in})}),
               inspect(sign_in)

        assert text =~ message
      end

      # Its own application only.
      assert {:ok, %Workload{sign_in: %{applications: []}}} =
               Workload.from_deployment(%{"spec" => spec(%{"signIn" => %{"applications" => []}})})

      assert {:ok, %Workload{sign_in: %{applications: ["pages"]}}} =
               Workload.from_deployment(%{
                 "spec" => spec(%{"signIn" => %{"applications" => ["pages"]}})
               })
    end

    test "are not joined by one per Service in the namespace" do
      assert pod(deployment())["enableServiceLinks"] == false
    end
  end

  describe "the secrets (D-99)" do
    @describetag evidence: "D-99"

    defp secret(name, version, path \\ nil),
      do: %{
        "name" => name,
        "path" => path || "environments/production/ledger/#{name}",
        "version" => version,
        "pinned" => false
      }

    test "are each given as the name in upper case, from one Secret, to the serving container alone" do
      workload = workload!(%{"secrets" => [secret("smtp_password", 2), secret("api_key", 1)]})
      name = Workload.secrets_name(workload)
      built = Workload.deployment(workload, settings())
      variables = variables(container(built))

      assert variables["SMTP_PASSWORD"] == {:secret, %{"name" => name, "key" => "SMTP_PASSWORD"}}
      assert variables["API_KEY"] == {:secret, %{"name" => name, "key" => "API_KEY"}}

      # #576: the migration is given none.
      refute Map.has_key?(variables(migration(built)), "SMTP_PASSWORD")
      refute Map.has_key?(variables(migration(built)), "API_KEY")

      assert Workload.secrets(workload, %{"smtp_password" => "s", "api_key" => "k"})["stringData"] ==
               %{"SMTP_PASSWORD" => "s", "API_KEY" => "k"}
    end

    test "name a Secret of their own versions: another version, another Secret" do
      one = workload!(%{"secrets" => [secret("smtp_password", 1)]})
      two = workload!(%{"secrets" => [secret("smtp_password", 2)]})

      refute Workload.secrets_name(one) == Workload.secrets_name(two)

      # The same version of a value set again after a deletion: another Secret, never the old one.
      before =
        workload!(%{
          "secrets" => [Map.put(secret("smtp_password", 1), "versionId", Ecto.UUID.generate())]
        })

      again =
        workload!(%{
          "secrets" => [Map.put(secret("smtp_password", 1), "versionId", Ecto.UUID.generate())]
        })

      refute Workload.secrets_name(before) == Workload.secrets_name(again)
      assert Workload.secrets_name(workload!()) == nil
      refute Map.has_key?(variables(container(deployment())), "SMTP_PASSWORD")
    end

    test "refuse a name EHOS gives every workload, a name twice, or a version that is none" do
      for secrets <- [
            [secret("database_url", 1)],
            [secret("pgpassword", 1)],
            [secret("secret_key_base", 1)],
            [secret("release_cookie", 1)],
            [secret("path", 1)],
            [secret("ld_preload", 1)],
            [Map.put(secret("key", 1), "versionId", "not-an-id")],
            [secret("key", 1), secret("key", 2)],
            [secret("key", 0)],
            [%{"name" => "key", "path" => "environments/production/ledger/key"}],
            for(i <- 1..33, do: secret("key#{i}", 1))
          ] do
        assert {:error, "InvalidSpec", _message} =
                 Workload.from_deployment(%{"spec" => spec(%{"secrets" => secrets})}),
               inspect(secrets)
      end
    end
  end

  describe "the Deployment (D-55)" do
    test "runs the image by digest, as a numeric user, with one replica and nothing mounted from the account" do
      deployment = deployment()
      pod = pod(deployment)

      assert deployment["metadata"]["name"] == "ledger"
      assert deployment["metadata"]["namespace"] == "ehos-env-production"
      assert deployment["spec"]["replicas"] == 1
      assert container(deployment)["image"] == @image
      assert migration(deployment)["image"] == @image
      assert pod["automountServiceAccountToken"] == false

      assert %{"runAsNonRoot" => true, "runAsUser" => 65_534, "runAsGroup" => 65_534} =
               pod["securityContext"]

      for container <- [container(deployment), migration(deployment)] do
        assert container["securityContext"] == %{
                 "allowPrivilegeEscalation" => false,
                 "readOnlyRootFilesystem" => true,
                 "capabilities" => %{"drop" => ["ALL"]}
               }
      end
    end

    test "rolls out without taking the running copy down, and is reported stalled after three minutes" do
      spec = deployment()["spec"]

      assert spec["strategy"]["rollingUpdate"]["maxUnavailable"] == 0
      assert spec["progressDeadlineSeconds"] == 180
    end

    test "runs the manifest's migrate command before the workload starts" do
      assert migration(deployment())["command"] == ["/app/bin/migrate"]
      assert migration(deployment())["name"] == "migrate"
    end

    @tag evidence: "D-98"
    test "seeds nothing unless its spec has a seed, which runs without a profile when none is named" do
      assert [_migrate] = pod(deployment())["initContainers"]

      seeded = deployment(%{"seed" => %{"command" => ["/app/bin/seed"]}})
      assert [_migrate, seed] = pod(seeded)["initContainers"]
      assert seed["command"] == ["/app/bin/seed"]
      refute Map.has_key?(variables(seed), "EHOS_SEED_PROFILE")
      assert variables(seed)["EHOS_SEED_RUN"] == "true"
    end

    @tag evidence: "D-221"
    test "marks the seed run in the seed's container alone, and unmarks every other" do
      seeded = deployment(%{"seed" => %{"command" => ["/app/bin/seed"], "profile" => "demo"}})
      assert [migrate, seed] = pod(seeded)["initContainers"]

      assert variables(seed)["EHOS_SEED_RUN"] == "true"
      # An `ENV EHOS_SEED_RUN=true` in the image must not reach the others: Kubernetes' env wins.
      assert variables(migrate)["EHOS_SEED_RUN"] == "false"
      assert variables(container(seeded))["EHOS_SEED_RUN"] == "false"
      assert variables(container(deployment()))["EHOS_SEED_RUN"] == "false"
    end

    test "is probed on its health port, which it names on no container port" do
      container = container(deployment())

      assert container["readinessProbe"]["httpGet"] == %{
               "path" => "/health/ready",
               "port" => 4001
             }

      assert container["livenessProbe"]["httpGet"] == %{"path" => "/health/live", "port" => 4001}
      assert container["startupProbe"]["httpGet"] == %{"path" => "/health/live", "port" => 4001}
      assert Enum.map(container["ports"], & &1["containerPort"]) == [4000, 4002]
    end

    test "selects its own pods, never a binding's grants Job, which carries the application's label" do
      deployment = deployment()
      selector = deployment["spec"]["selector"]["matchLabels"]

      job_labels =
        Binding.grants_job(workload!().binding, settings(), @instance_uid)["spec"]["template"][
          "metadata"
        ][
          "labels"
        ]

      assert selector == Workload.selector(workload!())

      assert Map.take(deployment["spec"]["template"]["metadata"]["labels"], Map.keys(selector)) ==
               selector

      refute Map.take(job_labels, Map.keys(selector)) == selector
    end

    test "names the installation's pull credential only when the installation has one" do
      refute Map.has_key?(pod(deployment()), "imagePullSecrets")

      with_credential = settings(%{pull_credential: "/etc/ehos/pull/.dockerconfigjson"})

      assert pod(deployment(%{}, with_credential))["imagePullSecrets"] == [
               %{"name" => "ehos-pull"}
             ]
    end

    test "mounts the data resource's CA and EHOS's, read-only, from the ConfigMaps trust-manager copies" do
      pod = pod(deployment())

      assert %{"name" => "data-ca", "configMap" => %{"name" => "ehos-data-ca"}} in pod["volumes"]
      assert %{"name" => "ehos-ca", "configMap" => %{"name" => "ehos-ca"}} in pod["volumes"]

      assert %{"name" => "data-ca", "mountPath" => "/etc/ehos/data-ca", "readOnly" => true} in container(
               deployment()
             )["volumeMounts"]
    end
  end

  describe "the Services, routes and rule (D-55)" do
    test "a Service per entry, <application> for web and <application>-<entry> otherwise, none on the health port" do
      services = Workload.services(workload!())

      assert Enum.map(services, & &1["metadata"]["name"]) == ["ledger", "ledger-api"]

      for service <- services do
        assert service["spec"]["type"] == "ClusterIP"
        assert service["spec"]["selector"] == Workload.selector(workload!())
        refute Enum.any?(service["spec"]["ports"], &(&1["port"] == 4001))
      end
    end

    test "an address per public entry only, in ehos-addresses, with one host under the environment (D-117)" do
      assert [{"ledger", service, ingress}] = Workload.addresses(workload!(), settings(), @uid)
      name = Workload.address_name(@uid, "ledger")

      for object <- [service, ingress] do
        assert object["metadata"]["name"] == name
        assert object["metadata"]["namespace"] == "ehos-addresses"
      end

      assert [%{"host" => "ledger.production.ehos.localhost", "http" => http}] =
               ingress["spec"]["rules"]

      assert [%{"backend" => %{"service" => %{"name" => ^name, "port" => %{"name" => "web"}}}}] =
               http["paths"]
    end

    # #1693: a caller's address and the public route name port 8080, so an entry that moves its
    # port keeps its address; the entry's own port is kept for an address given before.
    test "an entry's Service answers on port 8080 and on the entry's own port, both to the entry by name" do
      [web, api] = Workload.services(workload!())

      assert web["spec"]["ports"] == [
               %{"name" => "web", "port" => 8080, "targetPort" => "web", "protocol" => "TCP"},
               %{"name" => "0-own", "port" => 4000, "targetPort" => "web", "protocol" => "TCP"}
             ]

      assert api["spec"]["ports"] == [
               %{"name" => "api", "port" => 8080, "targetPort" => "api", "protocol" => "TCP"},
               %{"name" => "0-own", "port" => 4002, "targetPort" => "api", "protocol" => "TCP"}
             ]
    end

    test "an entry served on port 8080 has its Service answer once" do
      [served] =
        Workload.services(
          workload!(%{"serves" => [%{"name" => "web", "port" => 8080, "public" => true}]})
        )

      assert served["spec"]["ports"] == [
               %{"name" => "web", "port" => 8080, "targetPort" => "web", "protocol" => "TCP"}
             ]
    end

    test "an address's Service names the entry's own Service in its environment, on its port" do
      [{_host_label, service, _ingress}] = Workload.addresses(workload!(), settings(), @uid)

      assert service["spec"] == %{
               "type" => "ExternalName",
               "externalName" => "ledger.ehos-env-production.svc.cluster.local",
               "ports" => [%{"name" => "web", "port" => 8080, "protocol" => "TCP"}]
             }
    end

    test "an address is named afresh for an environment made again, and per host" do
      assert Workload.address_name(@uid, "ledger") != Workload.address_name(@other_uid, "ledger")
      assert Workload.address_name(@uid, "ledger") != Workload.address_name(@uid, "ledger-api")
      assert Workload.address_name(@uid, "ledger") =~ ~r/\Aehos-address-[0-9a-f]{20}\z/
    end

    test "an address carries the installation's class as Traefik's annotation and its annotations, and asks for a certificate when told to (D-62)" do
      plain =
        Workload.addresses(
          workload!(),
          settings(%{ingress: %{"className" => "", "annotations" => %{}, "tls" => false}}),
          @uid
        )

      [{_host_label, _service, plain}] = plain
      refute Map.has_key?(plain["spec"], "ingressClassName")
      refute Map.has_key?(plain["spec"], "tls")
      refute Map.has_key?(plain["metadata"], "annotations")

      issuer = %{"cert-manager.io/cluster-issuer" => "ehos-local-ca"}

      [{_host_label, _service, certified}] =
        Workload.addresses(
          workload!(),
          settings(%{
            ingress: %{"className" => "traefik", "annotations" => issuer, "tls" => true}
          }),
          @uid
        )

      # A Traefik that reads no IngressClass still reads the annotation (D-117).
      refute Map.has_key?(certified["spec"], "ingressClassName")

      assert certified["metadata"]["annotations"] ==
               Map.put(issuer, "kubernetes.io/ingress.class", "traefik")

      assert certified["spec"]["tls"] == [
               %{
                 "hosts" => ["ledger.production.ehos.localhost"],
                 "secretName" => "ehos-tls-" <> Workload.address_name(@uid, "ledger")
               }
             ]
    end

    test "the rule admits the ingress controller's pods to the public entries' ports, and is absent without one" do
      rule = Workload.network_policy(workload!(), settings())

      assert rule["metadata"]["name"] == "ehos-ingress-ledger"
      assert rule["spec"]["podSelector"] == %{"matchLabels" => Workload.selector(workload!())}
      assert rule["spec"]["policyTypes"] == ["Ingress"]

      # By the entry's name, which each pod resolves, as the callers' rule admits (#1613).
      assert [%{"from" => [from], "ports" => [%{"port" => "web", "protocol" => "TCP"}]}] =
               rule["spec"]["ingress"]

      assert from["podSelector"] == %{"matchLabels" => %{"app.kubernetes.io/name" => "traefik"}}

      private = [%{"name" => "web", "port" => 4000, "public" => false}]
      assert Workload.network_policy(workload!(%{"serves" => private}), settings()) == nil
    end

    test "the client key is a new Ed25519 JWK each time it is made, with its thumbprint as kid (D-68)" do
      first = Workload.sign_in_key(workload!())
      second = Workload.sign_in_key(workload!())

      assert first["metadata"]["name"] == "ehos-sign-in-key-ledger"
      # Changed only by deleting it, which a new key replaces.
      assert first["immutable"] == true
      jwk = Jason.decode!(first["stringData"]["client.jwk"])

      assert jwk |> Map.keys() |> Enum.sort() == ~w(alg crv d kid kty use x)
      assert %{"kty" => "OKP", "crv" => "Ed25519", "use" => "sig", "alg" => "Ed25519"} = jwk

      # RFC 7638: SHA-256 over the required members, in lexicographic order, without spaces.
      canonical = ~s({"crv":"Ed25519","kty":"OKP","x":"#{jwk["x"]}"})

      assert jwk["kid"] ==
               Base.url_encode64(:crypto.hash(:sha256, canonical), padding: false)

      refute first["stringData"] == second["stringData"]
    end

    test "the client key's public half is the same JWK without d, and only D-68's key has one" do
      json = Workload.sign_in_key(workload!())["stringData"]["client.jwk"]
      jwk = Jason.decode!(json)

      assert Workload.public_key(json) == {:ok, Map.delete(jwk, "d")}

      other =
        Workload.sign_in_key(workload!())["stringData"]["client.jwk"] |> Jason.decode!()

      for invalid <- [
            Map.put(jwk, "kid", "another"),
            Map.put(jwk, "use", "enc"),
            Map.put(jwk, "alg", "EdDSA"),
            Map.put(jwk, "extra", "member"),
            Map.delete(jwk, "d"),
            Map.put(jwk, "x", 1),
            # The same bytes, padded: a thumbprint would match, the CRD would refuse it.
            Map.put(jwk, "x", jwk["x"] <> "="),
            # Not a key, and another key's private half under this public one.
            Map.put(jwk, "d", "garbage"),
            Map.put(jwk, "d", other["d"])
          ] do
        assert Workload.public_key(Jason.encode!(invalid)) == :error, inspect(invalid)
      end

      assert Workload.public_key("not json") == :error
      assert Workload.public_key("[]") == :error
    end

    test "SECRET_KEY_BASE is new each time it is made, 64 random bytes" do
      first = Workload.secret_key_base(workload!())
      second = Workload.secret_key_base(workload!())

      assert first["metadata"]["name"] == "ehos-secret-key-base-ledger"
      refute first["stringData"] == second["stringData"]
      assert byte_size(first["stringData"]["secret_key_base"]) == 86
    end

    test "every object carries the managed-by, environment and application labels" do
      workload = workload!()

      objects =
        [
          Workload.deployment(workload, settings()),
          Workload.network_policy(workload, settings())
        ] ++ Workload.services(workload)

      for object <- objects do
        assert object["metadata"]["labels"] == %{
                 "app.kubernetes.io/managed-by" => "ehos-operator",
                 "ehos.empowered.house/environment" => "production",
                 "ehos.empowered.house/application" => "ledger"
               }
      end
    end

    test "an address carries them too, with its host's first label and its namespace's uid" do
      [{_host_label, service, ingress}] = Workload.addresses(workload!(), settings(), @uid)

      for object <- [service, ingress] do
        assert object["metadata"]["labels"] == %{
                 "app.kubernetes.io/managed-by" => "ehos-operator",
                 "ehos.empowered.house/environment" => "production",
                 "ehos.empowered.house/application" => "ledger",
                 "ehos.empowered.house/host" => "ledger",
                 "ehos.empowered.house/namespace-uid" => @uid
               }
      end
    end
  end

  describe "a spec the operator makes nothing from" do
    test "is refused with the reason, whatever the definition let through" do
      long = String.duplicate("a", 60)

      for {change, message} <- [
            {%{"image" => "ghcr.io/empoweredhouse/ledger:latest"}, "not pinned by digest"},
            {%{"application" => "Ledger"}, "not a name EHOS gives"},
            {%{"health" => nil}, "nowhere to probe"},
            {%{"health" => %{"port" => 80, "ready" => "/r", "live" => "/l"}},
             "not a port and two paths"},
            {%{"serves" => [%{"name" => "web", "port" => 4001, "public" => true}]},
             "uses the health port"},
            {%{
               "serves" => [
                 %{"name" => "web", "port" => 4000, "public" => true},
                 %{"name" => "web", "port" => 4002, "public" => false}
               ]
             }, "share a name or a port"},
            {%{"serves" => [%{"name" => "Web", "port" => 4000, "public" => true}]},
             "is not a name, a port"},
            {%{
               "application" => long,
               "serves" => [%{"name" => "admin", "port" => 4000, "public" => true}]
             }, "longer than 63 characters"},
            {%{"data" => nil}, "migrates a schema it is not bound to"},
            {%{"migrate" => []}, "not a list of arguments"},
            {%{"migrate" => [1]}, "not a list of arguments"},
            {%{"data" => nil, "migrate" => nil, "seed" => %{"command" => ["/app/bin/seed"]}},
             "seeds a schema it is not bound to"},
            {%{"seed" => %{"command" => []}}, "seed command is not a list of arguments"},
            {%{"seed" => %{"profile" => "demo"}}, "seed has no command"},
            {%{"seed" => %{"command" => ["/app/bin/seed"], "profile" => "Demo!"}},
             "seed profile is not a word"}
          ] do
        assert {:error, "InvalidSpec", reason} =
                 Workload.from_deployment(%{"spec" => spec(change)})

        assert reason =~ message, "#{inspect(change)}: #{reason}"
      end

      assert Workload.from_deployment(%{
               "spec" => spec(%{"data" => %{"resource" => "shared", "schema" => "other"}})
             }) ==
               {:error, "InvalidBinding",
                "The deployment's data binding names no valid resource or place, or a schema that is not ehos_<application>_<environment>."}
    end

    test "but a long application's web is its own name, which fits" do
      long = String.duplicate("a", 63)
      serves = [%{"name" => "web", "port" => 4000, "public" => true}]

      assert {:ok, %Workload{}} =
               Workload.from_deployment(%{
                 "spec" =>
                   spec(%{
                     "application" => long,
                     "serves" => serves,
                     "data" => nil,
                     "migrate" => nil
                   })
               })
    end
  end

  describe "hosts outside the installation (D-135, #918)" do
    test "are read sorted, each a name with its port" do
      workload =
        workload!(%{
          "egress" => [
            %{"host" => "z.example.gov", "port" => 443},
            %{"host" => "a.example.gov", "port" => 8443}
          ]
        })

      assert workload.egress == [{"a.example.gov", 8443}, {"z.example.gov", 443}]
      assert workload!().egress == []
    end

    test "refuse an address, a pattern, a port out of range, a pair twice, or more than 32" do
      for egress <- [
            [%{"host" => "140.82.113.21", "port" => 443}],
            [%{"host" => "*.example.gov", "port" => 443}],
            [%{"host" => "register.example.gov", "port" => 0}],
            [%{"host" => "register.example.gov"}],
            List.duplicate(%{"host" => "register.example.gov", "port" => 443}, 2),
            for(n <- 1..33, do: %{"host" => "h#{n}.example.gov", "port" => 443}),
            "register.example.gov"
          ] do
        assert {:error, "InvalidSpec", _message} =
                 Workload.from_deployment(%{"spec" => spec(%{"egress" => egress})}),
               inspect(egress)
      end
    end

    test "refuse a secret named as a variable the proxy is given in, but only beside a host" do
      hosts = [%{"host" => "register.example.gov", "port" => 443}]

      assert {:error, "InvalidSpec", message} =
               Workload.from_deployment(%{
                 "spec" => spec(%{"egress" => hosts, "secrets" => [secret("https_proxy", 1)]})
               })

      assert message =~ "HTTPS_PROXY"

      assert {:ok, _workload} =
               Workload.from_deployment(%{
                 "spec" => spec(%{"secrets" => [secret("https_proxy", 1)]})
               })
    end

    test "give the workload a rule to its own proxy alone, on its port" do
      workload = workload!(%{"egress" => [%{"host" => "register.example.gov", "port" => 443}]})
      rule = Workload.egress_policy(workload)

      assert rule["metadata"]["name"] == "ehos-egress-ledger"
      assert rule["spec"]["podSelector"]["matchLabels"] == Workload.selector(workload)
      assert rule["spec"]["policyTypes"] == ["Egress"]

      assert [%{"to" => [peer], "ports" => [%{"port" => 3128}]}] = rule["spec"]["egress"]

      assert peer["namespaceSelector"]["matchLabels"] == %{
               "kubernetes.io/metadata.name" => "ehos-egress"
             }

      assert peer["podSelector"]["matchLabels"] == Workload.proxy_selector(workload)
      assert Workload.egress_policy(workload!()) == nil
    end

    test "name a proxy no other application or environment shares, a Service's name at most" do
      names = %{application: "ledger", environment: "production"}
      name = Workload.proxy_name(names)

      assert name =~ ~r/\Aehos-proxy-[0-9a-f]{20}\z/
      refute name == Workload.proxy_name(%{names | environment: "staging"})
      refute name == Workload.proxy_name(%{names | application: "billing"})

      long = %{application: String.duplicate("a", 63), environment: String.duplicate("e", 53)}
      assert byte_size(Workload.proxy_name(long)) <= 63
    end
  end

  describe "the CPU and memory it asks for (D-143)" do
    @describetag evidence: "D-143"

    defp containers(deployment),
      do: pod(deployment)["initContainers"] ++ pod(deployment)["containers"]

    test "the serving container, the migration and the seed request the CPU, and the memory as request and limit" do
      deployment =
        deployment(%{
          "compute" => %{"cpu" => "250m", "memory" => "1Gi"},
          "seed" => %{"command" => ["/app/bin/seed"]}
        })

      assert Enum.map(containers(deployment), & &1["name"]) == ["migrate", "seed", "app"]

      for container <- containers(deployment) do
        assert container["resources"] == %{
                 "requests" => %{"cpu" => "250m", "memory" => "1Gi"},
                 "limits" => %{"memory" => "1Gi"}
               },
               container["name"]
      end
    end

    test "a key left out is left to the LimitRange, and no CPU limit is ever set" do
      cpu_only = deployment(%{"compute" => %{"cpu" => "1.5"}})

      for container <- containers(cpu_only),
          do: assert(container["resources"] == %{"requests" => %{"cpu" => "1.5"}})

      memory_only = deployment(%{"compute" => %{"memory" => "768Mi"}})

      for container <- containers(memory_only) do
        assert container["resources"] == %{
                 "requests" => %{"memory" => "768Mi"},
                 "limits" => %{"memory" => "768Mi"}
               }
      end
    end

    test "memory of at least 16Mi is taken, at the floor itself too" do
      for memory <- ~w(16Mi 16384Ki 17M) do
        [container] = pod(deployment(%{"compute" => %{"memory" => memory}}))["containers"]
        assert container["resources"]["limits"] == %{"memory" => memory}, memory
      end
    end

    test "without compute, no container names its resources, as before ehos.yaml/v7" do
      deployment = deployment(%{"seed" => %{"command" => ["/app/bin/seed"]}})
      for container <- containers(deployment), do: refute(Map.has_key?(container, "resources"))
    end

    test "a compute that is not CPU and memory as quantities of more than nothing is refused" do
      for compute <- [
            %{},
            %{"gpu" => "1"},
            %{"cpu" => "250m", "gpu" => "1"},
            %{"cpu" => "lots"},
            %{"cpu" => "0"},
            %{"memory" => "0Mi"},
            %{"memory" => "8Mi"},
            %{"memory" => "16383Ki"},
            %{"memory" => "512"},
            %{"memory" => "1.5Gi"},
            %{"cpu" => "1e3"},
            %{"memory" => 1024},
            %{"memory" => "999999999999999Ei"},
            %{"memory" => String.duplicate("1", 21)},
            "1Gi"
          ] do
        assert {:error, "InvalidSpec",
                "The deployment's compute is not CPU and memory as quantities."} =
                 Workload.from_deployment(%{"spec" => spec(%{"compute" => compute})}),
               inspect(compute)
      end
    end
  end
end
