defmodule Ehos.InstallationTest do
  # D-87, D-90 (#349): where the installation runs and what it uses, read by the console and the
  # API through one function, behind D-82's platform capabilities.
  use Ehos.DataCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.InstallationCluster
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Installation

  @digest String.duplicate("a", 64)

  @moduletag evidence: "D-90"
  @moduletag :capture_log

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{scope: Scope.for_person(administrator)}
  end

  defp environment_named(prefix) do
    environment_fixture(%{name: "#{prefix}-#{System.unique_integer([:positive])}"})
  end

  defp reading_of(environments, name), do: Enum.find(environments, &(&1.name == name))

  doctest Ehos.Installation, only: [from_env!: 1, domain_name?: 1]

  describe "read/1" do
    test "gives each node's capacity and use, and each environment's quota and use", c do
      production = environment_named("production")
      staging = environment_named("staging")

      mock_list(%{
        nodes: [node_object()],
        node_metrics: [node_metrics()],
        quotas: [
          quota(production.name, %{
            "pods" => "2",
            "requests.cpu" => "200m",
            "requests.memory" => "512Mi",
            "limits.memory" => "1Gi"
          }),
          quota(staging.name)
        ],
        pod_metrics: [
          pod_metrics(production.name, "ledger", "8280561n", "286820Ki"),
          pod_metrics(production.name, "ledger", "1m", "1Mi"),
          pod_metrics(production.name, "appunite-equipment", "8559802n", "268704Ki")
        ]
      })

      assert {:ok, reading} = Installation.read(c.scope)
      assert reading.quotas == :available
      assert reading.usage == :available
      assert reading.description.console == "https://ehos.test"

      assert reading.nodes == [
               %{
                 name: "k3d-ehos-server-0",
                 capacity: %{cpu_millicores: 14_000, memory_bytes: 8_217_473_024},
                 allocatable: %{cpu_millicores: 14_000, memory_bytes: 8_217_473_024},
                 used: %{cpu_millicores: 299, memory_bytes: 4_866_347_008}
               }
             ]

      assert %{
               quota: %{
                 cpu_requests_millicores: 2000,
                 memory_requests_bytes: 4_294_967_296,
                 memory_limits_bytes: 8_589_934_592,
                 pods: 20
               },
               requested: %{
                 cpu_requests_millicores: 200,
                 memory_requests_bytes: 536_870_912,
                 memory_limits_bytes: 1_073_741_824,
                 pods: 2
               },
               used: %{cpu_millicores: 18, memory_bytes: 569_905_152},
               applications: [
                 %{
                   name: "appunite-equipment",
                   pods: 1,
                   used: %{cpu_millicores: 9, memory_bytes: 275_152_896}
                 },
                 %{name: "ledger", pods: 2, used: %{cpu_millicores: 9, memory_bytes: 294_752_256}}
               ]
             } = reading_of(reading.environments, production.name)

      assert %{used: %{cpu_millicores: 0, memory_bytes: 0}, applications: []} =
               reading_of(reading.environments, staging.name)
    end

    # #349's review: an object labelled for one environment in another namespace is not its.
    test "counts only the quota and pods in an environment's own namespace", c do
      production = environment_named("production")
      elsewhere = &put_in(&1, ["metadata", "namespace"], "default")

      mock_list(%{
        nodes: [node_object()],
        node_metrics: [node_metrics()],
        quotas: [
          quota(production.name, %{"pods" => "1"}),
          elsewhere.(quota(production.name, %{"pods" => "9"}))
        ],
        pod_metrics: [
          pod_metrics(production.name, "ledger", "1m", "1Mi"),
          elsewhere.(pod_metrics(production.name, "intruder", "5", "5Gi"))
        ]
      })

      assert {:ok, reading} = Installation.read(c.scope)

      assert %{
               requested: %{pods: 1},
               used: %{cpu_millicores: 1},
               applications: [%{name: "ledger"}]
             } = reading_of(reading.environments, production.name)
    end

    test "reads a quota written with Kubernetes' shorthand for requests", c do
      production = environment_named("production")
      hard = %{"cpu" => "1", "memory" => "2Gi", "pods" => "20"}
      quota = put_in(quota(production.name), ["spec", "hard"], hard)

      mock_list(%{nodes: [node_object()], node_metrics: [node_metrics()], quotas: [quota]})

      assert {:ok, reading} = Installation.read(c.scope)

      assert %{quota: %{cpu_requests_millicores: 1000, memory_requests_bytes: 2_147_483_648}} =
               reading_of(reading.environments, production.name)
    end

    # #349's review: one list that fails leaves the others shown, and says which it was.
    test "says which list failed, and shows the others", c do
      production = environment_named("production")

      mock_list(%{
        nodes: {:error, :timeout},
        node_metrics: [node_metrics()],
        quotas: [quota(production.name)],
        pod_metrics: []
      })

      assert {:ok, reading} = Installation.read(c.scope)
      assert %{nodes: nil, quotas: :available, usage: :available} = reading
      assert %{quota: %{pods: 20}} = reading_of(reading.environments, production.name)
    end

    # #349's review: the metrics API is any backend's to serve, and what it sends is read, not
    # trusted.
    test "reads past what is not an object, a client that throws, and the smaller of two limits",
         c do
      production = environment_named("production")
      shapeless = %{"metadata" => ["not", "an", "object"], "containers" => "none"}

      quota =
        put_in(quota(production.name), ["spec", "hard"], %{"cpu" => "1", "requests.cpu" => "4"})

      mock_list_throwing(
        %{
          nodes: [node_object(), shapeless, "a node", %{"status" => []}],
          quotas: [quota, shapeless],
          pod_metrics: [shapeless, pod_metrics(production.name, "ledger", "1m", "1Mi")]
        },
        :node_metrics
      )

      assert {:ok, reading} = Installation.read(c.scope)
      assert [%{name: "k3d-ehos-server-0", used: nil}] = reading.nodes
      assert reading.usage == :unavailable

      assert %{quota: %{cpu_requests_millicores: 1000}} =
               reading_of(reading.environments, production.name)
    end

    test "shows an environment whose namespace is not made yet without a quota", c do
      new = environment_named("new")
      mock_list(%{nodes: [node_object()], node_metrics: [node_metrics()]})

      assert {:ok, reading} = Installation.read(c.scope)

      assert %{quota: nil, requested: nil, used: %{cpu_millicores: 0}, applications: []} =
               reading_of(reading.environments, new.name)
    end

    test "says the usage is unavailable without the metrics API, and shows the rest", c do
      production = environment_named("production")

      mock_list(%{
        nodes: [node_object()],
        node_metrics: {:error, :not_found},
        quotas: [quota(production.name, %{"requests.cpu" => "100m"})],
        pod_metrics: {:error, :not_found}
      })

      assert {:ok, reading} = Installation.read(c.scope)
      assert reading.quotas == :available
      assert reading.usage == :unavailable
      assert [%{capacity: %{cpu_millicores: 14_000}, used: nil}] = reading.nodes

      assert %{quota: %{pods: 20}, requested: %{cpu_requests_millicores: 100}, used: nil} =
               reading_of(reading.environments, production.name)
    end

    test "shows no node's use beside environments' none when only one metric is listed", c do
      mock_list(%{
        nodes: [node_object()],
        node_metrics: [node_metrics()],
        pod_metrics: {:error, :timeout}
      })

      assert {:ok, %{usage: :unavailable, nodes: [%{used: nil}]}} = Installation.read(c.scope)
    end

    test "says what it could not list, and shows the description", c do
      environment = environment_named("production")

      mock_list(%{
        nodes: {:error, :timeout},
        node_metrics: {:error, :timeout},
        quotas: {:error, {:forbidden, "denied"}},
        pod_metrics: {:error, :timeout}
      })

      assert {:ok, reading} = Installation.read(c.scope)
      assert %{nodes: nil, quotas: :unavailable, usage: :unavailable} = reading
      assert %{console: "https://ehos.test"} = reading.description

      assert %{quota: nil, requested: nil, used: nil} =
               reading_of(reading.environments, environment.name)
    end

    test "refuses someone without a platform capability, recorded, and asks nothing" do
      reader = person_fixture()
      bind_role(reader, "ehos.people_reader")

      for person <- [person_fixture(), reader] do
        assert Installation.read(Scope.for_person(person)) == {:error, :forbidden}
      end

      assert Installation.read(nil) == {:error, :forbidden}

      rows =
        Repo.all(
          from e in Event,
            where: e.action == "installation.read",
            select: %{outcome: e.outcome, reason: e.reason, capability: e.capability}
        )

      assert [_, _, _] = rows

      assert Enum.all?(
               rows,
               &(&1 == %{
                   outcome: :refused,
                   reason: "missing_capability",
                   capability: "ehos.application.register"
                 })
             )
    end

    test "opens to a platform capability held for one application only" do
      mock_list(%{})

      assert {:ok, %{quotas: :available}} =
               Installation.read(Scope.for_person(platform_viewer_fixture()))
    end
  end

  describe "from_env!/1" do
    test "reads the DNS records and four eyes; the description is Ehos.Console's" do
      assert Installation.from_env!(%{}) ==
               [
                 domain_records: :off,
                 allowed_domains: [],
                 allowed_image_prefixes: nil,
                 four_eyes: false
               ]
    end

    @tag evidence: "D-237"
    test "reads the prefixes an environment runs images from, once each" do
      env = %{
        "EHOS_IMAGES_ALLOWED" =>
          ~s(["ghcr.io/empoweredhouse/","r.example:5000/x/","ghcr.io/empoweredhouse/"])
      }

      assert Installation.from_env!(env)[:allowed_image_prefixes] ==
               ["ghcr.io/empoweredhouse/", "r.example:5000/x/"]
    end

    @tag evidence: "D-237"
    test "refuses image prefixes the chart would not take, an empty list and not a list" do
      for json <- [
            ~s(["ghcr.io/empoweredhouse"]),
            ~s(["GHCR.io/"]),
            ~s(["ghcr.io/x'/"]),
            "[]",
            ~s("ghcr.io/"),
            "{"
          ] do
        assert_raise ArgumentError, ~r/EHOS_IMAGES_ALLOWED/, fn ->
          Installation.from_env!(%{"EHOS_IMAGES_ALLOWED" => json})
        end
      end
    end

    test "reads the domains a person may map, once each" do
      env = %{"EHOS_DOMAINS_ALLOWED" => ~s(["client.example","other.example","client.example"])}

      assert Installation.from_env!(env)[:allowed_domains] == ["client.example", "other.example"]
    end

    test "refuses allowed domains that are not lowercase A-labels of two labels, and not a list" do
      for json <- [~s(["Client.example"]), ~s(["example"]), ~s(["client.example."]), ~s("x"), "{"] do
        assert_raise ArgumentError, ~r/EHOS_DOMAINS_ALLOWED/, fn ->
          Installation.from_env!(%{"EHOS_DOMAINS_ALLOWED" => json})
        end
      end
    end
  end

  describe "database_channel_binding/0" do
    @tag evidence: "D-240"
    test "is in the reading, as the governance plane's Repo was started with it", c do
      stub(Ehos.Installation.SettingsMock, :database_channel_binding, fn -> :prefer end)
      mock_list(%{})

      assert {:ok, %{database_channel_binding: :prefer}} = Installation.read(c.scope)
      assert Installation.database_channel_binding() == :prefer
    end

    @tag evidence: "D-240"
    test "is logged as a warning at start when it is not require, with what it leaves open" do
      for {binding, said} <- [
            prefer:
              "EHOS signs in to its own database with channel binding at prefer, not require.",
            disable: "EHOS signs in to its own database without channel binding."
          ] do
        stub(Ehos.Installation.SettingsMock, :database_channel_binding, fn -> binding end)

        log =
          ExUnit.CaptureLog.capture_log([level: :warning], fn ->
            :ok = Installation.log_database_channel_binding()
          end)

        assert log =~ said
        assert log =~ "can take the password"
        assert log =~ "governance.database.channelBinding"
        assert Installation.database_channel_binding_risk() =~ said
      end
    end

    @tag evidence: "D-240"
    test "logs nothing, and names no risk, at require" do
      stub(Ehos.Installation.SettingsMock, :database_channel_binding, fn -> :require end)

      assert ExUnit.CaptureLog.capture_log(fn ->
               :ok = Installation.log_database_channel_binding()
             end) == ""

      assert Installation.database_channel_binding_risk() == nil
    end
  end

  describe "image_allowed/1" do
    @tag evidence: "D-237"
    test "allows an image under a prefix the installation allows" do
      stub(Ehos.Installation.SettingsMock, :allowed_image_prefixes, fn ->
        ["ghcr.io/empoweredhouse/"]
      end)

      assert Installation.image_allowed("ghcr.io/empoweredhouse/ledger@sha256:" <> @digest) == :ok
    end

    @tag evidence: "D-237"
    test "refuses an image under no prefix the installation allows, with the prefixes" do
      stub(Ehos.Installation.SettingsMock, :allowed_image_prefixes, fn ->
        ["ghcr.io/empoweredhouse/"]
      end)

      assert Installation.image_allowed("ghcr.io/client-org/demo@sha256:" <> @digest) ==
               {:error, :image_not_allowed,
                details: %{"allowed_prefixes" => ["ghcr.io/empoweredhouse/"]}}

      assert Installation.image_refusal() ==
               "This installation runs only images under ghcr.io/empoweredhouse/. Push the " <>
                 "image under one of them, or ask an operator to add its prefix with " <>
                 "`ehosctl upgrade --allowed-image-prefix <prefix>`."
    end

    @tag evidence: "D-237"
    test "checks no prefix when the governance plane was started without them, and says so" do
      stub(Ehos.Installation.SettingsMock, :allowed_image_prefixes, fn -> nil end)

      assert Installation.image_allowed("quay.io/anyone/anything@sha256:" <> @digest) == :ok

      assert ExUnit.CaptureLog.capture_log(fn -> :ok = Installation.log_unchecked_images() end) =~
               "EHOS_IMAGES_ALLOWED is not set"

      assert Installation.image_refusal() ==
               "This installation does not run images under the prefix of the image. Ask an " <>
                 "operator to add its prefix with `ehosctl upgrade --allowed-image-prefix <prefix>`."
    end
  end

  # `throwing`'s list throws, as a client that fails past its own errors would; the others are
  # served from `lists`, as `mock_list/1` serves them.
  defp mock_list_throwing(lists, throwing) do
    stub(Ehos.Installation.ClusterMock, :list, fn
      ^throwing -> throw(:nothing)
      kind -> {:ok, Map.get(lists, kind, [])}
    end)
  end
end
