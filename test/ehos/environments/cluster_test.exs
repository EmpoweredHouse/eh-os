defmodule Ehos.Environments.ClusterTest do
  # D-55: the governance plane writes EhosEnvironment objects in ehos-system and reads back what the
  # operator reported, over HTTPS against a fake API server.
  use ExUnit.Case, async: true, group: :kubernetes_api
  use Hammox.Protect, module: Ehos.Environments.ClusterImpl, behaviour: Ehos.Environments.Cluster

  import Ehos.FakeKubernetes, only: [respond: 3, status: 4]
  import Plug.Conn, only: [get_req_header: 2]

  alias Ehos.Environments.Cluster
  alias Ehos.Environments.Environment
  alias Ehos.FakeKubernetes

  @production_eu %Environment{
    id: "6a1c3a2e-0000-4000-8000-000000000001",
    name: "production-eu",
    type: :production
  }

  @moduletag :tmp_dir
  @moduletag evidence: "D-55"

  # The fake API server is reached through the Kubernetes client itself.
  setup do
    Hammox.stub_with(Ehos.Cluster.ClientMock, Ehos.Cluster.ClientImpl)
    :ok
  end

  @path "/apis/ehos.empowered.house/v1alpha1/namespaces/ehos-system/ehosenvironments"

  defp serve(%{tmp_dir: dir}, handler) do
    %{kubeconfig: path} = FakeKubernetes.start!(dir, handler)
    mock_conn({:kubeconfig, path, "fake"})
  end

  defp object(name, conditions, extra \\ %{}) do
    %{
      "metadata" => Map.merge(%{"name" => name, "namespace" => "ehos-system"}, extra),
      "spec" => %{"type" => "production"},
      "status" => %{"conditions" => conditions}
    }
  end

  test "writes the environment's object with server-side apply, as the governance plane",
       context do
    test = self()

    serve(context, fn conn ->
      send(
        test,
        {conn.method, conn.request_path, conn.query_string, conn.assigns.body,
         get_req_header(conn, "content-type")}
      )

      respond(conn, 200, conn.assigns.body)
    end)

    assert apply_environment(@production_eu) == :ok

    assert_received {"PATCH", path, query, body, ["application/apply-patch+yaml"]}
    assert path == @path <> "/production-eu"
    assert URI.decode_query(query) == %{"fieldManager" => "ehos-governance", "force" => "true"}

    assert body == %{
             "apiVersion" => "ehos.empowered.house/v1alpha1",
             "kind" => "EhosEnvironment",
             "metadata" => %{
               "name" => "production-eu",
               "namespace" => "ehos-system",
               # #2172: the environment it was written for.
               "annotations" => %{
                 "ehos.empowered.house/environment-id" => "6a1c3a2e-0000-4000-8000-000000000001"
               }
             },
             "spec" => %{"type" => "production"}
           }
  end

  @tag evidence: "D-98"
  test "writes an environment's own quota and limits, and only what it names",
       context do
    test = self()

    serve(context, fn conn ->
      send(test, {:body, conn.assigns.body})
      respond(conn, 200, conn.assigns.body)
    end)

    limits = [
      %{
        "type" => "Container",
        "defaultRequest" => %{"cpu" => "100m", "memory" => "128Mi"},
        "default" => %{"memory" => "256Mi"},
        "max" => %{"memory" => "1Gi"}
      }
    ]

    assert apply_environment(%Environment{
             name: "ledger-pr-1",
             type: :ephemeral,
             quota: %{"pods" => "6"},
             limits: limits
           }) == :ok

    assert_received {:body, %{"spec" => spec}}
    assert spec == %{"type" => "ephemeral", "quota" => %{"pods" => "6"}, "limits" => limits}

    # One made before D-98 has neither, and gets the chart's ephemeral ones.
    assert apply_environment(%Environment{name: "old", type: :ephemeral}) == :ok
    assert_received {:body, %{"spec" => %{"type" => "ephemeral"} = spec}}
    refute Map.has_key?(spec, "quota")

    # D-143: a production environment's own, as it names them, and none once it is cleared.
    assert apply_environment(%Environment{
             name: "eu",
             type: :production,
             quota: %{"pods" => "8"}
           }) == :ok

    assert_received {:body, %{"spec" => spec}}
    assert spec == %{"type" => "production", "quota" => %{"pods" => "8"}}

    assert apply_environment(%Environment{name: "eu", type: :production}) == :ok
    assert_received {:body, %{"spec" => %{"type" => "production"} = spec}}
    assert spec == %{"type" => "production"}
  end

  test "deletes the object, and one that is gone already is no error", context do
    serve(context, fn
      %{path_info: [_, _, _, _, _, _, "gone"]} = conn -> status(conn, 404, "NotFound", "gone")
      %{path_info: [_, _, _, _, _, _, "busy"]} = conn -> status(conn, 403, "Forbidden", "no")
      conn -> respond(conn, 200, %{"kind" => "Status", "status" => "Success"})
    end)

    assert delete_environment("review-1") == :ok
    assert delete_environment("gone") == :ok
    assert delete_environment("busy") == {:error, {:forbidden, "no"}}
  end

  test "reads what the operator reported on one object, or on every one", context do
    ready = %{"type" => "Ready", "status" => "True", "reason" => "Realised", "message" => "ok"}

    failing = %{
      "type" => "Ready",
      "status" => "False",
      "reason" => "NotApplied",
      "message" => "no"
    }

    serve(context, fn
      %{method: "GET", path_info: [_, _, _, _, _, "ehosenvironments"]} = conn ->
        respond(conn, 200, %{
          "items" => [
            object("production", [ready]),
            object("review-1", [failing], %{"deletionTimestamp" => "2026-09-29T10:00:00Z"}),
            object("review-2", [])
          ]
        })

      %{path_info: [_, _, _, _, _, _, "missing"]} = conn ->
        status(conn, 404, "NotFound", "not found")

      %{method: "GET"} = conn ->
        respond(conn, 200, object("production", [%{"type" => "Other"}, ready]))
    end)

    assert environment_status("production") ==
             {:ok,
              %{
                type: "production",
                ready: true,
                reason: "Realised",
                message: "ok",
                clamped: nil,
                deleting: false,
                delivery: [],
                parked: %{
                  count: 0,
                  counts: nil,
                  full: false,
                  unseen: 0,
                  messages: [],
                  lost: [],
                  requested: []
                }
              }}

    assert environment_status("missing") == {:error, :not_found}

    assert {:ok, statuses} = environment_statuses()

    assert statuses["review-1"] == %{
             type: "production",
             ready: false,
             reason: "NotApplied",
             message: "no",
             clamped: nil,
             deleting: true,
             delivery: [],
             parked: %{
               count: 0,
               counts: nil,
               full: false,
               unseen: 0,
               messages: [],
               lost: [],
               requested: []
             }
           }

    assert statuses["review-2"] == %{
             type: "production",
             ready: :unknown,
             reason: nil,
             message: nil,
             clamped: nil,
             deleting: false,
             delivery: [],
             parked: %{
               count: 0,
               counts: nil,
               full: false,
               unseen: 0,
               messages: [],
               lost: [],
               requested: []
             }
           }
  end

  test "reads no environment's object when the API server gives no items", context do
    serve(context, fn conn ->
      respond(conn, 200, %{"kind" => "EhosEnvironmentList", "items" => nil})
    end)

    assert environment_statuses() == {:ok, %{}}
  end

  # #2113: the list of environments shows neither, and the records may be many.
  test "reads neither delivery nor what is parked of every environment, only of one", context do
    delivery = %{
      "consumer" => "office_sledger",
      "application" => "office",
      "event" => "billing.invoice_issued.v1",
      "engineConsumer" => "office.ledger:inbox:invoices",
      "problems" => []
    }

    # r-1 is handled, r-2 waits: neither shows in the list, r-2 alone in the one environment.
    parked = %{
      "count" => 2,
      "counts" => [%{"consumer" => "office_sledger", "count" => 2}],
      "handled" => ["r-1"]
    }

    serve(context, fn conn ->
      object =
        "production"
        |> object([])
        |> put_in(["status", "eventsDelivery"], [delivery])
        |> put_in(["status", "eventsParked"], parked)
        |> Map.put("spec", %{
          "eventsParkedRequests" => [
            %{"id" => "r-1", "action" => "drop", "consumer" => "office_sledger", "sequence" => 3},
            %{"id" => "r-2", "action" => "deliver", "consumer" => "office_sledger"}
          ]
        })

      case conn.path_info do
        [_, _, _, _, _, "ehosenvironments"] -> respond(conn, 200, %{"items" => [object]})
        _one -> respond(conn, 200, object)
      end
    end)

    assert {:ok, %{"production" => listed}} = environment_statuses()
    assert listed.delivery == []
    assert listed.parked.count == 0
    assert listed.parked.requested == []

    assert {:ok, one} = environment_status("production")
    assert [%{consumer: "office_sledger"}] = one.delivery
    assert one.parked.count == 2
    assert one.parked.counts == %{"office_sledger" => 2}
    assert [%{id: "r-2"}] = one.parked.requested
  end

  # A proxy in front of the API server may answer 200 with something that is no list: every
  # environment would read as not in the cluster.
  test "refuses an answer to the list that has no items", context do
    serve(context, fn conn -> respond(conn, 200, %{"kind" => "Status"}) end)

    assert environment_statuses() == {:error, :not_a_list}
  end

  # D-143 (#1013): what the operator held to the ceiling, from its QuotaClamped condition.
  test "reads what the operator held to the ceiling" do
    ready = %{"type" => "Ready", "status" => "True", "reason" => "Realised"}

    clamped = %{
      "type" => "QuotaClamped",
      "status" => "True",
      "reason" => "AboveCeiling",
      "message" =>
        "Applied within the installation's ceiling: pods 30 is held to the ceiling's 20."
    }

    within = %{clamped | "status" => "False", "reason" => "WithinCeiling"}

    assert %{clamped: "Applied within" <> _} =
             Cluster.status(%{"status" => %{"conditions" => [ready, clamped]}})

    assert %{clamped: nil} =
             Cluster.status(%{"status" => %{"conditions" => [ready, within]}})
  end

  # #2107: how each durable consumer for events takes its messages, as the operator read it.
  test "reads how each durable consumer takes its messages" do
    recorded = %{
      "consumer" => "office_sbilling_dinvoice__issued_dv1_soffice_dledger_cinbox_cinvoices",
      "application" => "office",
      "event" => "billing.invoice_issued.v1",
      "engineConsumer" => "office.ledger:inbox:invoices",
      "waiting" => 2,
      "unacknowledged" => 1,
      "redelivered" => 1,
      "ackFloor" => 4,
      "floor" => 6,
      "since" => "2026-12-04T10:00:00Z",
      "missedAt" => "2026-12-04T11:00:00Z",
      "problems" => ["missed", "atRisk", "stuck", "unheard-of"]
    }

    assert Cluster.status(%{"status" => %{"eventsDelivery" => [recorded]}}).delivery == [
             %{
               consumer: "office_sbilling_dinvoice__issued_dv1_soffice_dledger_cinbox_cinvoices",
               application: "office",
               event: "billing.invoice_issued.v1",
               engine_consumer: "office.ledger:inbox:invoices",
               waiting: 2,
               unacknowledged: 1,
               redelivered: 1,
               since: ~U[2026-12-04 10:00:00Z],
               missed_at: ~U[2026-12-04 11:00:00Z],
               problems: [:missed, :at_risk, :stuck]
             }
           ]
  end

  # D-216: what is parked, and the requests of people the operator has not done yet.
  test "reads what is parked, and the requests not done yet" do
    parked = %{
      "sequence" => 3,
      "consumer" => "office_sledger",
      "application" => "office",
      "event" => "billing.invoice_issued.v1",
      "engineConsumer" => "office.ledger:inbox:invoices",
      "id" => "event-5",
      "publishedAt" => "2026-12-04T09:00:00Z",
      "parkedAt" => "2026-12-04T10:00:00Z",
      "deliveries" => 10,
      "reason" => nil
    }

    object = %{
      "spec" => %{
        "eventsParkedRequests" => [
          %{"id" => "r-1", "action" => "drop", "consumer" => "office_sledger", "sequence" => 3},
          %{"id" => "r-2", "action" => "deliver", "consumer" => "office_sledger"}
        ]
      },
      "status" => %{
        "eventsParked" => %{
          "count" => 4,
          "full" => true,
          "unseen" => 1,
          "messages" => [parked],
          "lost" => [%{parked | "sequence" => nil}],
          "handled" => ["r-1"],
          # D-218: why the operator's last pass could not do a request.
          "waiting" => [%{"id" => "r-2", "reason" => "no room", "sequence" => 7}]
        }
      }
    }

    message = %{
      sequence: 3,
      consumer: "office_sledger",
      application: "office",
      event: "billing.invoice_issued.v1",
      engine_consumer: "office.ledger:inbox:invoices",
      id: "event-5",
      published_at: ~U[2026-12-04 09:00:00Z],
      parked_at: ~U[2026-12-04 10:00:00Z],
      deliveries: 10,
      reason: nil
    }

    assert Cluster.status(object).parked == %{
             count: 4,
             counts: nil,
             full: true,
             unseen: 1,
             messages: [message],
             lost: [%{message | sequence: nil}],
             requested: [
               %{
                 id: "r-2",
                 action: :deliver,
                 consumer: "office_sledger",
                 sequence: nil,
                 parked_id: nil,
                 parked_at: nil,
                 waiting: "no room",
                 waiting_sequence: 7
               }
             ]
           }
  end

  @tag evidence: "D-216"
  test "adds a request about parked messages as a writer of its own, keeping those not done",
       context do
    test = self()

    serve(context, fn
      %{method: "GET"} = conn ->
        respond(conn, 200, %{
          "metadata" => %{"name" => "production-eu", "resourceVersion" => "41"},
          "spec" => %{
            "eventsParkedRequests" => [
              %{"id" => "r-1", "action" => "drop", "consumer" => "a"},
              %{"id" => "r-2", "action" => "deliver", "consumer" => "b"}
            ]
          },
          "status" => %{"eventsParked" => %{"handled" => ["r-1"]}}
        })

      %{method: "PATCH"} = conn ->
        send(test, {:patch, conn.query_string, conn.assigns.body})
        respond(conn, 200, conn.assigns.body)
    end)

    request = %{
      id: "r-3",
      action: :drop,
      consumer: "c",
      sequence: 7,
      parked_id: "event-5",
      parked_at: ~U[2026-12-04 10:00:00Z]
    }

    assert request_parked(@production_eu, [request]) == {:ok, [request.id]}

    assert_received {:patch, query, body}

    assert URI.decode_query(query) == %{
             "fieldManager" => "ehos-governance-parked",
             "force" => "true"
           }

    assert body["metadata"]["resourceVersion"] == "41"

    assert body["spec"] == %{
             "eventsParkedRequests" => [
               %{"id" => "r-2", "action" => "deliver", "consumer" => "b"},
               %{
                 "id" => "r-3",
                 "action" => "drop",
                 "consumer" => "c",
                 "sequence" => 7,
                 "parkedId" => "event-5",
                 "parkedAt" => "2026-12-04T10:00:00Z"
               }
             ]
           }
  end

  # #2172: a new environment that took a removed one's name has an object of its own; a request
  # decided for the removed one does nothing to it.
  @tag evidence: "D-216"
  test "writes no request on the object of another environment of the same name", context do
    test = self()
    another = "6a1c3a2e-0000-4000-8000-000000000002"

    serve(context, fn
      %{method: "GET"} = conn ->
        respond(conn, 200, %{
          "metadata" => %{
            "name" => "production-eu",
            "resourceVersion" => "41",
            "annotations" => %{"ehos.empowered.house/environment-id" => another}
          }
        })

      %{method: "PATCH"} = conn ->
        send(test, :patched)
        respond(conn, 200, conn.assigns.body)
    end)

    request = %{
      id: "r-1",
      action: :drop,
      consumer: "c",
      sequence: nil,
      parked_id: nil,
      parked_at: nil
    }

    assert request_parked(@production_eu, [request]) == {:error, :not_found}
    refute_received :patched

    # Its own object, and one written before objects named their environment, take it.
    for annotations <- [%{"ehos.empowered.house/environment-id" => @production_eu.id}, nil] do
      serve(context, fn
        %{method: "GET"} = conn ->
          metadata = %{"name" => "production-eu", "resourceVersion" => "41"}

          respond(conn, 200, %{
            "metadata" =>
              if(annotations, do: Map.put(metadata, "annotations", annotations), else: metadata)
          })

        %{method: "PATCH"} = conn ->
          send(test, :patched)
          respond(conn, 200, conn.assigns.body)
      end)

      assert request_parked(@production_eu, [request]) == {:ok, ["r-1"]}
      assert_received :patched
    end
  end

  @tag evidence: "D-216"
  test "keeps the place of a request written already, and adds the new ones after it", context do
    test = self()
    drop = %{"id" => "r-1", "action" => "drop", "consumer" => "a", "sequence" => 3}
    other = %{"id" => "r-0", "action" => "drop", "consumer" => "b"}

    serve(context, fn
      %{method: "GET"} = conn ->
        respond(conn, 200, %{
          "metadata" => %{"name" => "production-eu", "resourceVersion" => "41"},
          "spec" => %{"eventsParkedRequests" => [drop, other]}
        })

      %{method: "PATCH"} = conn ->
        send(test, {:patch, conn.assigns.body})
        respond(conn, 200, conn.assigns.body)
    end)

    requests =
      for {id, action, sequence} <- [{"r-1", :drop, 3}, {"r-2", :deliver, nil}],
          do: %{
            id: id,
            action: action,
            consumer: "a",
            sequence: sequence,
            parked_id: nil,
            parked_at: nil
          }

    assert request_parked(@production_eu, requests) == {:ok, ["r-1", "r-2"]}
    assert_received {:patch, body}

    assert body["spec"]["eventsParkedRequests"] == [
             drop,
             other,
             %{"id" => "r-2", "action" => "deliver", "consumer" => "a"}
           ]
  end

  @tag evidence: "D-216"
  test "writes no more requests than the object holds, and answers those it took", context do
    test = self()
    held = for n <- 1..99, do: %{"id" => "r-#{n}", "action" => "drop", "consumer" => "a"}

    serve(context, fn
      %{method: "GET"} = conn ->
        respond(conn, 200, %{
          "metadata" => %{"name" => "production-eu", "resourceVersion" => "41"},
          "spec" => %{"eventsParkedRequests" => held}
        })

      %{method: "PATCH"} = conn ->
        send(test, {:patch, conn.assigns.body})
        respond(conn, 200, conn.assigns.body)
    end)

    requests =
      for id <- ["r-100", "r-101"],
          do: %{
            id: id,
            action: :drop,
            consumer: "a",
            sequence: nil,
            parked_id: nil,
            parked_at: nil
          }

    assert request_parked(@production_eu, requests) == {:ok, ["r-100"]}
    assert_received {:patch, body}
    assert length(body["spec"]["eventsParkedRequests"]) == 100
  end

  @tag evidence: "D-216"
  test "does not write again a request the operator did already", context do
    test = self()

    serve(context, fn
      %{method: "GET"} = conn ->
        respond(conn, 200, %{
          "metadata" => %{"name" => "production-eu", "resourceVersion" => "41"},
          "spec" => %{"eventsParkedRequests" => []},
          "status" => %{"eventsParked" => %{"handled" => ["r-1"]}}
        })

      %{method: "PATCH"} = conn ->
        send(test, :patched)
        respond(conn, 200, conn.assigns.body)
    end)

    request = %{
      id: "r-1",
      action: :drop,
      consumer: "a",
      sequence: nil,
      parked_id: nil,
      parked_at: nil
    }

    assert request_parked(@production_eu, [request]) == {:ok, [request.id]}
    refute_received :patched
  end

  @tag evidence: "D-216"
  test "reads the requests again when another was written meanwhile, and keeps both", context do
    test = self()
    {:ok, reads} = Agent.start_link(fn -> 0 end)

    serve(context, fn
      %{method: "GET"} = conn ->
        read = Agent.get_and_update(reads, &{&1, &1 + 1})

        requests =
          if read == 0, do: [], else: [%{"id" => "r-1", "action" => "drop", "consumer" => "a"}]

        respond(conn, 200, %{
          "metadata" => %{"name" => "production-eu", "resourceVersion" => "#{40 + read}"},
          "spec" => %{"eventsParkedRequests" => requests}
        })

      %{method: "PATCH"} = conn ->
        send(test, {:patch, conn.assigns.body})

        if conn.assigns.body["metadata"]["resourceVersion"] == "40",
          do: respond(conn, 409, %{"reason" => "Conflict", "message" => "modified"}),
          else: respond(conn, 200, conn.assigns.body)
    end)

    request = %{
      id: "r-2",
      action: :deliver,
      consumer: "b",
      sequence: nil,
      parked_id: nil,
      parked_at: nil
    }

    assert request_parked(@production_eu, [request]) == {:ok, [request.id]}

    assert_received {:patch, %{"metadata" => %{"resourceVersion" => "40"}}}
    assert_received {:patch, %{"metadata" => %{"resourceVersion" => "41"}} = body}

    assert body["spec"]["eventsParkedRequests"] == [
             %{"id" => "r-1", "action" => "drop", "consumer" => "a"},
             %{"id" => "r-2", "action" => "deliver", "consumer" => "b"}
           ]
  end

  test "is refused when no connection is configured" do
    mock_conn(nil)

    assert environment_status("production") == {:error, :not_configured}
  end

  defp mock_conn(conn),
    do: Hammox.stub(Ehos.Environments.SettingsMock, :cluster_conn, fn -> conn end)
end
