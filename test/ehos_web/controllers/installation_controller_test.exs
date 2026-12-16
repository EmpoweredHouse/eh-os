defmodule EhosWeb.InstallationControllerTest do
  # Stage 7, step 11 (#349): where the installation runs and what it uses, through EHOS's API, from
  # the function the Installation page calls (D-90), behind D-82's platform capabilities.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.InstallationCluster
  import Hammox

  alias Ehos.Audit.Event
  alias Ehos.Repo

  @moduletag evidence: "D-90"
  @moduletag :capture_log

  setup :verify_on_exit!

  setup do
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")
    %{operator: operator}
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)
    put_req_header(conn, "authorization", "Bearer #{token}")
  end

  test "reads the installation, its nodes and each environment's use against its quota", c do
    environment = environment_fixture(%{name: "production-#{System.unique_integer([:positive])}"})

    mock_list(%{
      nodes: [node_object()],
      node_metrics: [node_metrics()],
      quotas: [quota(environment.name, %{"requests.cpu" => "100m", "pods" => "1"})],
      pod_metrics: [pod_metrics(environment.name, "ledger", "8280561n", "286820Ki")]
    })

    reading = c.conn |> as(c.operator) |> get(~p"/api/v1/installation") |> json_response(200)

    # #749: as the tests' configuration has it; the tests' server does not serve, so it records none.
    assert reading["four_eyes"] == %{"on" => true, "since" => nil}
    # D-240: as the tests' settings have it.
    assert reading["database_channel_binding"] == "require"

    assert reading["installation"] == %{
             "name" => nil,
             "provider" => nil,
             "region" => nil,
             "size" => nil,
             "console" => "https://ehos.test"
           }

    assert reading["ehos"] == %{
             "version" => Ehos.Version.version(),
             "commit" => nil,
             "installed_at" => nil
           }

    assert %{"quotas" => "available", "usage" => "available"} = reading

    assert reading["nodes"] == [
             %{
               "name" => "k3d-ehos-server-0",
               "capacity" => %{"cpu_millicores" => 14_000, "memory_bytes" => 8_217_473_024},
               "allocatable" => %{"cpu_millicores" => 14_000, "memory_bytes" => 8_217_473_024},
               "used" => %{"cpu_millicores" => 299, "memory_bytes" => 4_866_347_008}
             }
           ]

    assert Enum.find(reading["environments"], &(&1["name"] == environment.name)) == %{
             "name" => environment.name,
             "quota" => %{
               "cpu_requests_millicores" => 2000,
               "memory_requests_bytes" => 4_294_967_296,
               "memory_limits_bytes" => 8_589_934_592,
               "pods" => 20
             },
             "requested" => %{
               "cpu_requests_millicores" => 100,
               "memory_requests_bytes" => 0,
               "memory_limits_bytes" => 0,
               "pods" => 1
             },
             "used" => %{"cpu_millicores" => 8, "memory_bytes" => 293_703_680},
             "applications" => [
               %{
                 "name" => "ledger",
                 "pods" => 1,
                 "used" => %{"cpu_millicores" => 8, "memory_bytes" => 293_703_680}
               }
             ]
           }
  end

  test "says what it could not read, and still answers 200", c do
    mock_list(%{nodes: [node_object()], node_metrics: {:error, :not_found}})

    assert %{"quotas" => "available", "usage" => "unavailable", "nodes" => [%{"used" => nil}]} =
             c.conn |> as(c.operator) |> get(~p"/api/v1/installation") |> json_response(200)
  end

  test "answers null nodes when they could not be listed", c do
    mock_list(%{nodes: {:error, :timeout}})

    assert c.conn |> as(c.operator) |> get(~p"/api/v1/installation") |> json_response(200) == %{
             "ehos" => %{
               "commit" => nil,
               "installed_at" => nil,
               "version" => Ehos.Version.version()
             },
             "database_channel_binding" => "require",
             "environments" => [],
             "four_eyes" => %{"on" => true, "since" => nil},
             "installation" => %{
               "console" => "https://ehos.test",
               "name" => nil,
               "provider" => nil,
               "region" => nil,
               "size" => nil
             },
             "nodes" => nil,
             "quotas" => "available",
             "usage" => "available"
           }
  end

  @tag evidence: "D-240"
  test "gives the governance plane's channel binding when the chart lowered it", c do
    stub(Ehos.Installation.SettingsMock, :database_channel_binding, fn -> :disable end)
    mock_list(%{})

    assert %{"database_channel_binding" => "disable"} =
             c.conn |> as(c.operator) |> get(~p"/api/v1/installation") |> json_response(200)
  end

  test "refuses someone with no platform capability, recorded as the API's, and asks nothing",
       c do
    nobody = person_fixture()

    assert %{"error" => "forbidden", "message" => "Reading the installation needs one of " <> _} =
             c.conn |> as(nobody) |> get(~p"/api/v1/installation") |> json_response(403)

    assert [%{reason: "missing_capability", via: :api, capability: "ehos.application.register"}] =
             Repo.all(
               from e in Event,
                 where: e.action == "installation.read" and e.outcome == :refused,
                 select: %{reason: e.reason, via: e.via, capability: e.capability}
             )
  end
end
