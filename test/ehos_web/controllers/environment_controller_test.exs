defmodule EhosWeb.EnvironmentControllerTest do
  # Stage 7, step 8 (#337): the environments and resources through EHOS's API, with the console's
  # checks, records and sentences.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Environments.Cluster
  alias Ehos.Environments.ClusterMock
  alias Ehos.Repo
  alias Ehos.Resources.Binding

  @moduletag evidence: "D-82"

  setup :verify_on_exit!

  setup do
    operator = person_fixture()
    bind_role(operator, "ehos.administrator")
    %{operator: operator, nobody: person_fixture()}
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  defp refused(action) do
    Repo.all(
      from e in Event,
        where: e.action == ^action and e.outcome == :refused,
        select: %{reason: e.reason, via: e.via, capability: e.capability}
    )
  end

  describe "reading" do
    test "lists and shows the environments, with their bindings, to a platform capability", c do
      env = environment_fixture(%{type: "production"})
      resource = resource_fixture(serves: :production)
      binding = default_binding_fixture(env, resource)
      mock_environment_status_not_found()

      names =
        c.conn |> as(c.operator) |> get(~p"/api/v1/environments") |> json_response(200)

      assert %{
               "name" => env.name,
               "type" => "production",
               "application" => nil,
               "template" => nil,
               "expires_at" => nil,
               "quota" => nil,
               "limits" => nil,
               "seed_profile" => nil,
               "template_entries" => nil
             } in names["environments"]

      assert %{"environment" => shown} =
               c.conn
               |> as(c.operator)
               |> get(~p"/api/v1/environments/#{env.name}")
               |> json_response(200)

      assert shown["bindings"] == [
               %{
                 "id" => binding.id,
                 "kind" => "postgres",
                 "resource" => resource.name,
                 "provider" => "cloudnativepg",
                 "application" => nil,
                 "schema" => nil,
                 "used" => false,
                 "data_ready_at" => nil
               }
             ]

      # No object in the cluster to say how its applications take their events.
      assert shown["events_taken"] == nil

      assert %{"resources" => resources} =
               c.conn |> as(c.operator) |> get(~p"/api/v1/resources") |> json_response(200)

      assert %{"kind" => "postgres", "serves" => "production"} =
               Enum.find(resources, &(&1["name"] == resource.name))
    end

    # #2107: how each application the caller may see there takes its events.
    @tag evidence: "D-206"
    test "shows how the applications the caller may see there take their events", c do
      env = environment_fixture()
      default_binding_fixture(env, resource_fixture(serves: :non_production))
      mock_apply_application_ok()
      mock_apply_deployment_ok()

      {:ok, _} =
        Ehos.Deployments.deploy(
          Scope.for_person(c.operator),
          env,
          "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64),
          File.read!("test/support/fixtures/manifests/ledger.v2.json")
          |> Jason.decode!()
          |> rename_manifest_v2("ledger8")
          |> Jason.encode!()
        )

      taking = %{
        consumer: "ledger8_sinvoices",
        application: "ledger8",
        event: "billing.invoice_issued.v1",
        engine_consumer: "ledger8.books:inbox:invoices",
        waiting: 3,
        unacknowledged: 1,
        redelivered: 7,
        since: ~U[2026-12-04 10:00:00Z],
        missed_at: ~U[2026-12-04 11:00:00Z],
        problems: [:missed, :at_risk, :stuck]
      }

      status = %{
        type: "ephemeral",
        ready: true,
        reason: "Realised",
        message: "In place.",
        clamped: nil,
        deleting: false,
        # An application the caller may not see there.
        delivery: [taking, %{taking | application: "payroll", consumer: "payroll_sinvoices"}],
        parked: %{
          count: 0,
          counts: nil,
          full: false,
          unseen: 0,
          messages: [],
          lost: [],
          # D-218: a request the operator could not do, and why.
          requested: [
            %{
              id: "r-1",
              action: :deliver,
              consumer: "ledger8_sinvoices",
              sequence: nil,
              parked_id: nil,
              parked_at: nil,
              waiting: "no room",
              waiting_sequence: nil
            }
          ]
        }
      }

      # #2123: one read of the environment's status for both.
      expect(ClusterMock, :environment_status, 1, fn _name -> {:ok, status} end)

      assert %{
               "environment" => %{
                 "events_taken" => taken,
                 "events_parked" => %{
                   "count" => 0,
                   "messages" => [],
                   "requested" => [
                     %{"id" => "r-1", "action" => "deliver", "waiting" => "no room"}
                   ]
                 }
               }
             } =
               c.conn
               |> as(c.operator)
               |> get(~p"/api/v1/environments/#{env.name}")
               |> json_response(200)

      assert taken == [
               %{
                 "application" => "ledger8",
                 "event" => "billing.invoice_issued.v1",
                 "engine_consumer" => "ledger8.books:inbox:invoices",
                 "waiting" => 3,
                 "unacknowledged" => 1,
                 "redelivered" => 7,
                 "since" => "2026-12-04T10:00:00Z",
                 "missed_at" => "2026-12-04T11:00:00Z",
                 "problems" => ["missed", "atRisk", "stuck"]
               }
             ]
    end

    # #2114: a person bound to one application there does not see another deployed beside it,
    # as `.claude/review.md`'s "What a person may see" asks.
    @tag evidence: "D-206"
    test "shows a person bound to one application there only that one's events", c do
      env = environment_fixture()
      default_binding_fixture(env, resource_fixture(serves: :non_production))
      mock_apply_application_ok()
      mock_apply_deployment_ok()

      [ledger, _beside] =
        for name <- ["ledger8", "ledger9"] do
          {:ok, deployment} =
            Ehos.Deployments.deploy(
              Scope.for_person(c.operator),
              env,
              "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64),
              File.read!("test/support/fixtures/manifests/ledger.v2.json")
              |> Jason.decode!()
              |> rename_manifest_v2(name)
              |> Jason.encode!()
            )

          deployment
        end

      bound = person_fixture()

      bind_role(
        bound,
        "ehos.application_administrator",
        {:application, ledger.application_id, env.id}
      )

      taking = %{
        consumer: "ledger8_sinvoices",
        application: "ledger8",
        event: "billing.invoice_issued.v1",
        engine_consumer: "ledger8.books:inbox:invoices",
        waiting: 0,
        unacknowledged: 0,
        redelivered: 0,
        since: nil,
        missed_at: nil,
        problems: []
      }

      beside = %{
        taking
        | application: "ledger9",
          consumer: "ledger9_sinvoices",
          engine_consumer: "ledger9.books:inbox:invoices"
      }

      parked = %{
        sequence: 3,
        consumer: "ledger8_sinvoices",
        application: "ledger8",
        event: "billing.invoice_issued.v1",
        engine_consumer: "ledger8.books:inbox:invoices",
        id: "event-5",
        published_at: nil,
        parked_at: ~U[2026-12-04 10:00:00Z],
        deliveries: 10,
        reason: nil
      }

      parked_beside = %{
        parked
        | sequence: 4,
          consumer: "ledger9_sinvoices",
          application: "ledger9",
          engine_consumer: "ledger9.books:inbox:invoices"
      }

      requested = %{
        id: "r-1",
        action: :drop,
        consumer: nil,
        sequence: nil,
        parked_id: nil,
        parked_at: nil,
        waiting: nil,
        waiting_sequence: nil
      }

      status = %{
        type: "ephemeral",
        ready: true,
        reason: "Realised",
        message: "In place.",
        clamped: nil,
        deleting: false,
        delivery: [taking, beside],
        parked: %{
          count: 2,
          counts: nil,
          full: false,
          unseen: 0,
          messages: [parked, parked_beside],
          lost: [%{parked | sequence: 6}, %{parked_beside | sequence: 5}],
          requested: [
            %{requested | consumer: "ledger8_sinvoices"},
            %{requested | id: "r-2", consumer: "ledger9_sinvoices"}
          ]
        }
      }

      expect(ClusterMock, :environment_status, 1, fn _name -> {:ok, status} end)

      assert %{"environment" => shown} =
               c.conn
               |> as(bound)
               |> get(~p"/api/v1/environments/#{env.name}")
               |> json_response(200)

      assert Enum.map(shown["events_taken"], & &1["application"]) == ["ledger8"]
      assert Enum.map(shown["events_parked"]["messages"], & &1["sequence"]) == [3]
      assert Enum.map(shown["events_parked"]["lost"], & &1["sequence"]) == [6]
      assert Enum.map(shown["events_parked"]["requested"], & &1["id"]) == ["r-1"]
    end

    # D-216 (#2108): deliver again, or drop, a message parked there.
    @tag evidence: "D-216"
    test "asks the operator to deliver a parked message again, as the console does", c do
      env = environment_fixture()
      version = submit_manifest!(c.operator)
      application = Repo.get!(Ehos.Applications.Application, version.application_id)

      status =
        Cluster.status(%{
          "status" => %{
            "eventsParked" => %{
              "count" => 1,
              "messages" => [
                %{
                  "sequence" => 3,
                  "consumer" => "ours",
                  "application" => application.name,
                  "event" => "billing.invoice_issued.v1",
                  "engineConsumer" => "x:inbox:y",
                  "id" => "event-5",
                  "parkedAt" => "2026-12-04T10:00:00Z"
                }
              ]
            }
          }
        })

      stub(ClusterMock, :environment_status, fn _name -> {:ok, status} end)

      expect(ClusterMock, :request_parked, fn _environment,
                                              [%{action: :drop, sequence: 3} = request] ->
        {:ok, [request.id]}
      end)

      assert %{
               "request" => %{
                 "action" => "drop",
                 "consumer" => "ours",
                 "sequence" => 3,
                 "parked_id" => "event-5"
               }
             } =
               c.conn
               |> as(c.operator)
               |> post(~p"/api/v1/environments/#{env.name}/parked", %{
                 action: "drop",
                 consumer: "ours",
                 sequence: 3,
                 parked_id: "event-5"
               })
               |> json_response(202)

      # Another message has that sequence now than the one the caller chose.
      assert %{"error" => "not_found"} =
               c.conn
               |> as(c.operator)
               |> post(~p"/api/v1/environments/#{env.name}/parked", %{
                 action: "drop",
                 consumer: "ours",
                 sequence: 3,
                 parked_id: "event-4"
               })
               |> json_response(404)

      assert %{"error" => "invalid"} =
               c.conn
               |> as(c.operator)
               |> post(~p"/api/v1/environments/#{env.name}/parked", %{action: "resend"})
               |> json_response(422)

      assert %{"error" => "not_found"} =
               c.conn
               |> as(c.operator)
               |> post(~p"/api/v1/environments/#{env.name}/parked", %{
                 action: "drop",
                 consumer: "theirs"
               })
               |> json_response(404)

      # Delivering again to a consumer the operator reports in no delivery there.
      assert %{"error" => "not_in_force"} =
               c.conn
               |> as(c.operator)
               |> post(~p"/api/v1/environments/#{env.name}/parked", %{
                 action: "deliver",
                 consumer: "ours"
               })
               |> json_response(409)

      assert %{"error" => "not_found"} =
               c.conn
               |> as(c.operator)
               |> post(~p"/api/v1/environments/nowhere/parked", %{
                 action: "drop",
                 consumer: "ours"
               })
               |> json_response(404)

      assert %{"error" => "forbidden"} =
               c.conn
               |> as(c.nobody)
               |> post(~p"/api/v1/environments/#{env.name}/parked", %{
                 action: "drop",
                 consumer: "ours"
               })
               |> json_response(403)

      assert %{reason: "missing_capability", via: :api, capability: "ehos.application.register"} in refused(
               "parked_message.drop"
             )
    end

    # #2432: each request reads the cluster, so a caller asks a bounded number of them.
    test "refuses a request about parked messages past the caller's limit, with when to ask again",
         c do
      env = environment_fixture()
      key = "parked_message:#{c.operator.id}:#{env.id}"

      stub(Ehos.RateLimitMock, :hit, fn
        ^key, 60_000, 30, 1 ->
          {:deny, 12_400}

        other, window_ms, limit, increment ->
          Ehos.RateLimitImpl.hit(other, window_ms, limit, increment)
      end)

      conn =
        c.conn
        |> as(c.operator)
        |> post(~p"/api/v1/environments/#{env.name}/parked", %{action: "drop", consumer: "ours"})

      assert %{"error" => "too_many_calls"} = json_response(conn, 429)
      assert get_resp_header(conn, "retry-after") == ["13"]
      assert refused("parked_message.drop") == []
    end

    @tag evidence: "D-170"
    test "lists each resource with where it is, and a database outside with its check", c do
      instance = resource_fixture()
      outside = resource_fixture(provider: "external")
      object = ehos_resource_object(outside, :not_fit)
      mock_resource_objects({:ok, [object]})

      assert %{"resources" => resources} =
               c.conn |> as(c.operator) |> get(~p"/api/v1/resources") |> json_response(200)

      assert %{
               "provider" => "cloudnativepg",
               "host" => nil,
               "port" => nil,
               "database" => nil,
               "listed" => true,
               "state" => nil,
               "checked_at" => nil
             } = Enum.find(resources, &(&1["name"] == instance.name))

      assert %{
               "provider" => "external",
               "host" => "billing-db.example.com",
               "port" => 5432,
               "database" => "apps",
               "state" => "not_fit",
               "checked_at" => checked_at
             } = Enum.find(resources, &(&1["name"] == outside.name))

      assert checked_at == object["status"]["checkedAt"]
    end

    @tag evidence: "D-170"
    test "shows a resource, its check and its bindings, the members only to a manager", c do
      outside = resource_fixture(provider: "external")
      environment = environment_fixture(%{type: "production"})
      default_binding_fixture(environment, outside)
      reader = person_fixture()
      bind_role(reader, "ehos.registrar")

      group = %{
        "name" => "ehos_ledger_production_read",
        "members" => 1,
        "listed" => [%{"role" => "ana", "admin" => false, "inherit" => true, "set" => false}]
      }

      mock_resource_object({:ok, ehos_resource_object(outside, :fit, [group])})
      mock_resource_object({:ok, ehos_resource_object(outside, :fit, [group])})
      path = ~p"/api/v1/resources/#{outside.name}"

      assert %{"resource" => shown} = c.conn |> as(c.operator) |> get(path) |> json_response(200)

      assert %{
               "state" => "fit",
               "check" => %{
                 "server_version" => "17.2",
                 "lines" => [%{"name" => "reachable", "passed" => true} | _],
                 "groups" => [%{"members" => 1, "listed" => [%{"role" => "ana"}]}]
               },
               "bindings" => [%{"environment" => env_name, "application" => nil}]
             } = shown

      assert env_name == environment.name

      assert %{"resource" => %{"check" => %{"groups" => [%{"members" => 1, "listed" => nil}]}}} =
               c.conn |> as(reader) |> get(path) |> json_response(200)
    end

    # D-192: a database marked gone is not fit, and the operator's message says it is gone, as
    # `ehosctl resources show` prints it.
    @tag evidence: "D-192"
    test "shows a database outside marked gone as not fit, with the operator's message", c do
      outside = resource_fixture(provider: "external")
      mock_resource_object({:ok, ehos_resource_object(outside, :gone)})
      path = ~p"/api/v1/resources/#{outside.name}"

      assert %{
               "resource" => %{
                 "state" => "not_fit",
                 "check" => %{"message" => "The installation's values mark it gone for good."}
               }
             } = c.conn |> as(c.operator) |> get(path) |> json_response(200)
    end

    test "answers 404 for a resource of no name EHOS has, and 403 without a capability", c do
      assert %{"error" => "not_found"} =
               c.conn
               |> as(c.operator)
               |> get(~p"/api/v1/resources/nothing")
               |> json_response(404)

      assert %{"error" => "forbidden"} =
               c.conn |> as(c.nobody) |> get(~p"/api/v1/resources/nothing") |> json_response(403)
    end

    test "refuses someone with no platform capability, recorded, as the pages do", c do
      for path <- [~p"/api/v1/environments", ~p"/api/v1/environments/anything"] do
        assert %{
                 "error" => "forbidden",
                 "message" => "Reading the environments needs one of " <> _
               } =
                 c.conn |> as(c.nobody) |> get(path) |> json_response(403)
      end

      assert c.conn |> as(c.nobody) |> get(~p"/api/v1/resources") |> json_response(403) == %{
               "error" => "forbidden",
               "message" =>
                 "Reading the resources needs one of ehos.application.register, ehos.application.deploy, ehos.release.approve, ehos.environment.manage, ehos.environment.remove_production, ehos.resource.manage."
             }

      assert [_, _] = refused("environment.read")

      assert [%{reason: "missing_capability", via: :api, capability: "ehos.application.register"}] =
               refused("resource.read")
    end

    test "answers 404 for an environment of no name EHOS has", c do
      assert c.conn
             |> as(c.operator)
             |> get(~p"/api/v1/environments/nowhere")
             |> json_response(404) == %{
               "error" => "not_found",
               "message" => "That environment no longer exists."
             }
    end
  end

  describe "creating and removing" do
    test "creates an environment and writes its object, and removes it", c do
      mock_environment_status_not_found()
      mock_apply_environment_once()
      mock_delete_environment_once()
      name = "e#{System.unique_integer([:positive])}"

      assert %{"environment" => %{"name" => ^name, "type" => "production"}} =
               c.conn
               |> as(c.operator)
               |> post(~p"/api/v1/environments", %{name: name, type: "production"})
               |> json_response(201)

      # D-100: a removal names what it removes.
      assert c.conn
             |> as(c.operator)
             |> delete(~p"/api/v1/environments/#{name}", %{confirm: "another"})
             |> json_response(422) == %{
               "error" => "confirmation_required",
               "message" => "Type the environment's name to remove it."
             }

      assert %{"environment" => %{"name" => ^name}} =
               c.conn
               |> as(c.operator)
               |> delete(~p"/api/v1/environments/#{name}", %{confirm: name})
               |> json_response(200)

      assert c.conn
             |> as(c.operator)
             |> get(~p"/api/v1/environments/#{name}")
             |> json_response(404)
    end

    test "refuses an invalid name with its fields, and a reader, recorded", c do
      assert %{"error" => "invalid", "fields" => %{"name" => [_ | _]}} =
               c.conn
               |> as(c.operator)
               |> post(~p"/api/v1/environments", %{name: "Not A Name", type: "production"})
               |> json_response(422)

      reader = person_fixture()
      bind_role(reader, "ehos.application_administrator")

      assert %{
               "error" => "forbidden",
               "message" => "You cannot make this change to the environment." <> _
             } =
               c.conn
               |> as(reader)
               |> post(~p"/api/v1/environments", %{name: "anything", type: "production"})
               |> json_response(403)

      # Both are decisions, recorded as the console records them.
      assert "environment.create" |> refused() |> Enum.map(& &1.reason) |> Enum.sort() == [
               "forbidden",
               "invalid"
             ]
    end

    # D-133: an ephemeral one is taken down whole, so only one of another type is refused for this.
    test "refuses removing an environment something still names", c do
      env = environment_fixture(%{type: "production"})
      default_binding_fixture(env, resource_fixture(serves: :production))

      assert %{"error" => "in_use", "message" => "Other records still use this environment." <> _} =
               c.conn
               |> as(c.operator)
               |> delete(~p"/api/v1/environments/#{env.name}", %{confirm: env.name})
               |> json_response(409)
    end
  end

  # D-143 (#1013): an environment's own quota, as the environment page sets it.
  describe "an environment's own quota" do
    @describetag evidence: "D-143"

    test "is set, changed and cleared, each answering the environment", c do
      env = environment_fixture(%{type: "production"})
      mock_apply_environment_ok()

      assert %{
               "environment" => %{"quota" => %{"pods" => "8"}, "limits" => nil},
               "no_longer_fit" => []
             } =
               c.conn
               |> as(c.operator)
               |> patch(~p"/api/v1/environments/#{env.name}", %{"quota" => %{"pods" => 8}})
               |> json_response(200)

      limits = [%{"type" => "Container", "default" => %{"memory" => "1Gi"}}]

      assert %{"environment" => %{"quota" => %{"pods" => "8"}, "limits" => ^limits}} =
               c.conn
               |> as(c.operator)
               |> patch(~p"/api/v1/environments/#{env.name}", %{"limits" => limits})
               |> json_response(200)

      assert %{"environment" => %{"quota" => nil, "limits" => nil}} =
               c.conn
               |> as(c.operator)
               |> patch(~p"/api/v1/environments/#{env.name}", %{"quota" => nil, "limits" => nil})
               |> json_response(200)

      assert Repo.aggregate(
               from(e in Event,
                 where: e.action == "environment_quota.set" and e.outcome == :allowed
               ),
               :count
             ) == 3
    end

    test "refuses above the ceiling, an ephemeral environment, a reader and an unknown name", c do
      env = environment_fixture(%{type: "production"})
      ephemeral = environment_fixture()

      assert %{"error" => "invalid", "fields" => %{"quota" => [why]}} =
               c.conn
               |> as(c.operator)
               |> patch(~p"/api/v1/environments/#{env.name}", %{
                 "quota" => %{"requests.memory" => "16Gi"}
               })
               |> json_response(422)

      assert why =~ "more than the ceiling's 4Gi"

      assert c.conn
             |> as(c.operator)
             |> patch(~p"/api/v1/environments/#{ephemeral.name}", %{"quota" => %{"pods" => "1"}})
             |> json_response(422) == %{
               "error" => "ephemeral",
               "message" =>
                 "An ephemeral environment gets its quota and limits from its environment template. Change them on the Environment templates page."
             }

      # Asked for the capability before the name is looked up, and recorded.
      for name <- [env.name, "no-such-environment"] do
        assert %{"error" => "forbidden"} =
                 c.conn
                 |> as(c.nobody)
                 |> patch(~p"/api/v1/environments/#{name}", %{"quota" => %{"pods" => "1"}})
                 |> json_response(403)
      end

      assert length(Enum.filter(refused("environment_quota.set"), &(&1.reason == "forbidden"))) ==
               2

      assert c.conn
             |> as(c.operator)
             |> patch(~p"/api/v1/environments/no-such-environment", %{"quota" => %{}})
             |> json_response(404) == %{
               "error" => "not_found",
               "message" => "That environment no longer exists."
             }
    end
  end

  describe "binding" do
    test "binds a default and an application's own, and unbinds", c do
      env = environment_fixture()
      resource = resource_fixture(serves: :non_production)
      version = submit_manifest!(c.operator)
      application = Repo.get!(Ehos.Applications.Application, version.application_id)

      assert %{"binding" => %{"id" => default_id, "application" => nil, "resource" => name}} =
               c.conn
               |> as(c.operator)
               |> post(~p"/api/v1/environments/#{env.name}/bindings", %{resource: resource.name})
               |> json_response(201)

      assert name == resource.name

      assert %{"binding" => %{"application" => app, "schema" => "ehos_" <> _}} =
               c.conn
               |> as(c.operator)
               |> post(~p"/api/v1/environments/#{env.name}/bindings", %{
                 resource: resource.name,
                 application: application.name
               })
               |> json_response(201)

      assert app == application.name

      assert %{"binding" => %{"id" => ^default_id}} =
               c.conn
               |> as(c.operator)
               |> delete(~p"/api/v1/environments/#{env.name}/bindings/#{default_id}")
               |> json_response(200)

      refute Repo.get(Binding, default_id)
    end

    test "refuses a resource across D-57's line, one not classified, and unknown names", c do
      env = environment_fixture(%{type: "production"})
      path = ~p"/api/v1/environments/#{env.name}/bindings"

      assert %{
               "error" => "across_the_line",
               "message" => "A production environment can use only" <> _
             } =
               c.conn
               |> as(c.operator)
               |> post(path, %{resource: resource_fixture(serves: :non_production).name})
               |> json_response(422)

      assert c.conn
             |> as(c.operator)
             |> post(path, %{resource: resource_fixture(serves: nil).name})
             |> json_response(409) == %{
               "error" => "not_classified",
               "message" =>
                 "The class of that resource is not set. Set it on the Resources page first."
             }

      assert c.conn
             |> as(c.operator)
             |> post(path, %{resource: "nothing"})
             |> json_response(404) == %{
               "error" => "not_found",
               "message" => "There is no resource of that name."
             }

      assert c.conn |> as(c.operator) |> post(path, %{}) |> json_response(422) == %{
               "error" => "invalid",
               "message" => "resource is required."
             }

      assert c.conn
             |> as(c.operator)
             |> delete(~p"/api/v1/environments/#{env.name}/bindings/#{Ecto.UUID.generate()}")
             |> json_response(404) == %{
               "error" => "not_found",
               "message" => "That binding no longer exists."
             }
    end

    # #337: the capability is asked before any name the caller gave is looked up.
    test "tells a caller who may not bind or classify nothing of which names exist", c do
      env = environment_fixture()
      deployer = person_fixture()
      bind_role(deployer, "ehos.application_administrator")

      for body <- [%{resource: "nothing"}, %{resource: "nothing", application: "nothing"}] do
        assert %{
                 "error" => "forbidden",
                 "message" => "You cannot manage resources." <> _
               } =
                 c.conn
                 |> as(deployer)
                 |> post(~p"/api/v1/environments/#{env.name}/bindings", body)
                 |> json_response(403)
      end

      assert c.conn
             |> as(deployer)
             |> post(~p"/api/v1/resources/nothing/classify", %{serves: "production"})
             |> json_response(403) == %{
               "error" => "forbidden",
               "message" =>
                 "You cannot manage resources. Ask a person who manages role bindings for a role that grants ehos.resource.manage."
             }

      assert c.conn
             |> as(deployer)
             |> delete(~p"/api/v1/environments/nowhere/bindings/#{Ecto.UUID.generate()}")
             |> json_response(403) == %{
               "error" => "forbidden",
               "message" =>
                 "You cannot manage resources. Ask a person who manages role bindings for a role that grants ehos.resource.manage."
             }

      # D-82: whoever may read the environments learns nothing new from a name they do not find.
      assert c.conn
             |> as(deployer)
             |> delete(~p"/api/v1/environments/nowhere", %{confirm: "nowhere"})
             |> json_response(404) == %{
               "error" => "not_found",
               "message" => "That environment no longer exists."
             }

      assert %{"error" => "forbidden"} =
               c.conn
               |> as(c.nobody)
               |> delete(~p"/api/v1/environments/nowhere", %{confirm: "nowhere"})
               |> json_response(403)

      assert [_, _] = refused("resource.bind")
      assert [%{reason: "forbidden"}] = refused("resource.classify")
      assert [%{reason: "forbidden"}] = refused("resource.unbind")

      # What the caller gave, and nothing they did not.
      assert [%{"resource" => "nothing", "serves" => "production"}] =
               Repo.all(
                 from e in Event, where: e.action == "resource.classify", select: e.details
               )

      # Recorded as a read the caller could not make: no platform capability at all.
      assert [%{reason: "missing_capability"}] = refused("environment.remove")
    end

    # #1682 (D-170): the data of a database outside, dropped on purpose.
    test "forgets that a binding's data was ready, and refuses whoever may not", c do
      env = environment_fixture()
      resource = resource_fixture(serves: :non_production, provider: "external")
      version = submit_manifest!(c.operator)
      application = Repo.get!(Ehos.Applications.Application, version.application_id)

      {:ok, binding} =
        Ehos.Resources.bind_application(Scope.for_person(c.operator), env, application, resource)

      Repo.update!(Ecto.Changeset.change(binding, data_ready_at: DateTime.utc_now(:second)))
      path = ~p"/api/v1/environments/#{env.name}/bindings/#{binding.id}/data-ready"

      assert %{"error" => "forbidden"} =
               c.conn |> as(c.nobody) |> delete(path) |> json_response(403)

      assert [%{reason: "forbidden"}] = refused("resource.data_dropped")
      assert Repo.get!(Binding, binding.id).data_ready_at

      assert %{"binding" => %{"id" => id, "data_ready_at" => nil, "provider" => "external"}} =
               c.conn |> as(c.operator) |> delete(path) |> json_response(200)

      assert id == binding.id
      refute Repo.get!(Binding, binding.id).data_ready_at

      other = environment_fixture()

      assert c.conn
             |> as(c.operator)
             |> delete(~p"/api/v1/environments/#{other.name}/bindings/#{binding.id}/data-ready")
             |> json_response(404)
    end

    test "does not unbind a binding of another environment through this one", c do
      here = environment_fixture()
      there = environment_fixture()
      binding = default_binding_fixture(there, resource_fixture(serves: :non_production))

      assert c.conn
             |> as(c.operator)
             |> delete(~p"/api/v1/environments/#{here.name}/bindings/#{binding.id}")
             |> json_response(404)

      assert Repo.get(Binding, binding.id)
    end
  end

  describe "classifying" do
    test "sets a resource's class once, then refuses, recorded", c do
      resource = resource_fixture(serves: nil)
      path = ~p"/api/v1/resources/#{resource.name}/classify"

      assert %{"resource" => %{"serves" => "non_production"}} =
               c.conn
               |> as(c.operator)
               |> post(path, %{serves: "non_production"})
               |> json_response(200)

      assert %{
               "error" => "already_set",
               "message" => "The class of that resource is already set." <> _
             } =
               c.conn
               |> as(c.operator)
               |> post(path, %{serves: "production"})
               |> json_response(409)

      assert c.conn
             |> as(c.operator)
             |> post(~p"/api/v1/resources/#{resource_fixture(serves: nil).name}/classify", %{
               serves: 1
             })
             |> json_response(422) == %{
               "error" => "invalid",
               "message" =>
                 "That class is not valid. Choose production environments or non-production environments."
             }

      assert [_, _] = refused("resource.classify")
    end
  end

  defp mock_apply_environment_once,
    do: expect(ClusterMock, :apply_environment, fn _environment -> :ok end)

  defp mock_delete_environment_once,
    do: expect(ClusterMock, :delete_environment, fn _name -> :ok end)

  defp mock_resource_object(answer),
    do: expect(Ehos.Resources.ClusterMock, :resource_object, fn _name -> answer end)

  defp mock_resource_objects(answer),
    do: expect(Ehos.Resources.ClusterMock, :resource_objects, fn -> answer end)
end
