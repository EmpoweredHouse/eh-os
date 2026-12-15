defmodule Ehos.Operator.EnvironmentControllerTest do
  # D-55: the operator realises an environment as its namespace, binding, quota, limits and network
  # rules, holds it with a finalizer, and removes the namespace before letting the object go.
  use ExUnit.Case, async: true
  use Bonny.Axn.Test

  import Hammox

  alias Ehos.FakeJetStream
  alias Ehos.Operator.{Environment, EnvironmentController, KubeMock}
  alias Ehos.Operator.Nats.{ConnectorMock, Jwt, Keys, Nkey, Parking, Settings, Streams}

  @moduletag evidence: "D-55"
  # A refused write is logged as a warning, which the tests expect.
  @moduletag :capture_log

  @finalizer "ehos.empowered.house/environment"
  @namespace_uid "6c1f0e3a-0000-4000-8000-000000000000"
  # D-172: the EhosEnvironment's own uid, which labels the namespace made for it.
  @uid "e7a0c2d4-0000-4000-8000-000000000000"
  @invoices "billing.invoice_issued.v1"
  # A production account recorded at its storage (D-206).
  # D-216: four streams of 1 GiB, and two that park, in one more and 4 MiB.
  @account %{"eventsAccountBytes" => 5 * 1_073_741_824 + 4_194_304}
  @ledger "office.ledger:inbox:invoices"
  @ledger_name "office_sbilling_dinvoice__issued_dv1_soffice_dledger_cinbox_cinvoices"
  @billing %{"max_age" => 604_800_000_000_000, "max_bytes" => 1_073_741_824}

  # D-117, #828: what an environment's deployments left in ehos-addresses, found by its namespace's
  # uid, so none of an environment made again under its name; and, once that namespace is gone, by
  # the environment's name alone.
  @addresses %{
    "app.kubernetes.io/managed-by" => "ehos-operator",
    "ehos.empowered.house/environment" => "production",
    "ehos.empowered.house/namespace-uid" => @namespace_uid
  }
  @left %{
    "app.kubernetes.io/managed-by" => "ehos-operator",
    "ehos.empowered.house/environment" => "production"
  }

  setup :verify_on_exit!
  setup {Ehos.SettingsStubs, :real}

  defp environment(generation, opts \\ []) do
    metadata =
      %{
        "name" => "production",
        "namespace" => "ehos-system",
        "uid" => @uid,
        "generation" => generation,
        "resourceVersion" => "7"
      }
      |> maybe_put("finalizers", opts[:finalizers])
      |> maybe_put("deletionTimestamp", opts[:deleting] && "2026-09-29T10:00:00Z")

    %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosEnvironment",
      "metadata" => metadata,
      "spec" => %{"type" => opts[:type] || "production"},
      "status" => opts[:status] || %{}
    }
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp run(action, resource) do
    action
    |> axn(resource: resource, conn: %K8s.Conn{})
    |> EnvironmentController.call(EnvironmentController.init([]))
  end

  defp ready(result), do: condition(result, "Ready")
  defp clamped(result), do: condition(result, "QuotaClamped")

  defp condition(result, type),
    do: Enum.find(status(result)["conditions"], &(&1["type"] == type))

  defp our_namespace(opts \\ []) do
    namespace =
      put_in(
        Environment.namespace("production", opts[:of] || @uid, opts[:type] || "production"),
        ["metadata", "uid"],
        @namespace_uid
      )

    if opts[:deleting],
      do: put_in(namespace, ["metadata", "deletionTimestamp"], "2026-09-29T10:00:00Z"),
      else: namespace
  end

  defp made do
    receive do
      {:made, kind, name} -> [{kind, name} | made()]
    after
      0 -> []
    end
  end

  describe "a new environment" do
    test "gets the finalizer, then its namespace, its binding and the rest, in that order" do
      mock_finalizer_added()
      mock_realised(self())

      result = run(:add, environment(3))

      assert [
               {"Namespace", "ehos-env-production"},
               {"RoleBinding", "ehos-operator"},
               {"LimitRange", "ehos-environment"},
               {"ResourceQuota", "ehos-environment"} | policies
             ] = made()

      assert length(policies) == 4

      assert %{"status" => "True", "reason" => "Realised", "observedGeneration" => 3} =
               ready(result)

      assert status(result)["observedGeneration"] == 3
      assert [%{reason: "Realised"}] = events(result)
    end
  end

  describe "an ephemeral environment's quota and limits (D-98)" do
    @describetag evidence: "D-98"

    defp ephemeral(spec), do: put_in(environment(3, finalizers: [@finalizer]), ["spec"], spec)

    test "its own, within the chart's ceiling, are applied" do
      mock_resources(self())

      limits = [
        %{
          "type" => "Container",
          "defaultRequest" => %{
            "cpu" => "100m",
            "memory" => "128Mi",
            "ephemeral-storage" => "32Mi"
          },
          "default" => %{"memory" => "256Mi", "ephemeral-storage" => "256Mi"},
          "max" => %{"memory" => "512Mi", "ephemeral-storage" => "512Mi"}
        }
      ]

      # Every key the chart's ceiling, production's quota, bounds.
      quota = %{
        "pods" => "10",
        "limits.memory" => "1Gi",
        "requests.cpu" => "1",
        "requests.memory" => "512Mi",
        "limits.ephemeral-storage" => "4Gi",
        "requests.ephemeral-storage" => "512Mi"
      }

      result =
        run(:add, ephemeral(%{"type" => "ephemeral", "quota" => quota, "limits" => limits}))

      assert %{"status" => "True"} = ready(result)
      assert_received {"ResourceQuota", %{"hard" => ^quota}}
      assert_received {"LimitRange", %{"limits" => ^limits}}
    end

    test "a key the ceiling bounds that its quota leaves out gets the ceiling's, and one it no longer names is kept" do
      mock_resources(self())

      limits = [
        %{
          "type" => "Container",
          "defaultRequest" => %{"cpu" => "100m", "memory" => "128Mi"},
          "default" => %{"memory" => "256Mi"}
        }
      ]

      spec = %{
        "type" => "ephemeral",
        "quota" => %{"pods" => "5", "count/jobs.batch" => "2"},
        "limits" => limits
      }

      assert %{"status" => "True"} = ready(run(:add, ephemeral(spec)))

      assert_received {"ResourceQuota",
                       %{
                         "hard" => %{
                           "pods" => "5",
                           "count/jobs.batch" => "2",
                           "requests.cpu" => "2",
                           "requests.memory" => "4Gi",
                           "limits.memory" => "8Gi",
                           "requests.ephemeral-storage" => "2Gi",
                           "limits.ephemeral-storage" => "20Gi"
                         }
                       }}
    end

    # #586: an environment made before the chart bounded ephemeral-storage names none in its
    # limits, which its quota, filled with the ceiling's, would otherwise refuse every pod for.
    test "limits that name a resource nowhere get the chart's for it, and keep their own" do
      mock_resources(self())

      limits = [
        %{
          "type" => "Container",
          "defaultRequest" => %{"cpu" => "100m", "memory" => "128Mi"},
          "default" => %{"memory" => "256Mi"},
          "max" => %{"memory" => "512Mi"}
        }
      ]

      spec = %{"type" => "ephemeral", "quota" => %{"pods" => "5"}, "limits" => limits}

      assert %{"status" => "True"} = ready(run(:add, ephemeral(spec)))

      assert_received {"LimitRange",
                       %{
                         "limits" => [
                           %{
                             "type" => "Container",
                             "defaultRequest" => %{
                               "cpu" => "100m",
                               "memory" => "128Mi",
                               "ephemeral-storage" => "64Mi"
                             },
                             "default" => %{"memory" => "256Mi", "ephemeral-storage" => "1Gi"},
                             "max" => %{"memory" => "512Mi", "ephemeral-storage" => "1Gi"}
                           }
                         ]
                       }}
    end

    test "without any of its own, the chart's ephemeral ones are applied" do
      mock_resources(self())

      assert %{"status" => "True"} = ready(run(:add, ephemeral(%{"type" => "ephemeral"})))
      assert_received {"ResourceQuota", %{"hard" => %{"pods" => "6", "requests.cpu" => "500m"}}}
    end

    # D-143 amends D-98: a spec above a ceiling lowered under it is applied at the ceiling's values.
    @tag evidence: "D-143"
    test "above the ceiling are applied at the ceiling's values, and reported clamped" do
      mock_resources(self())

      spec = %{
        "type" => "ephemeral",
        "quota" => %{"pods" => "30", "limits.memory" => "1Gi"},
        "limits" => [
          %{
            "type" => "Container",
            "defaultRequest" => %{"cpu" => "100m", "memory" => "128Mi"},
            "default" => %{"memory" => "256Mi"},
            "max" => %{"memory" => "2Gi"}
          }
        ]
      }

      result = run(:add, ephemeral(spec))

      assert %{"status" => "True"} = ready(result)
      assert_received {"ResourceQuota", %{"hard" => %{"pods" => "20", "limits.memory" => "1Gi"}}}
      assert_received {"LimitRange", %{"limits" => [%{"max" => %{"memory" => "1Gi"}}]}}

      assert %{"status" => "True", "reason" => "AboveCeiling", "message" => message} =
               clamped(result)

      assert message =~ "pods 30 is held to the ceiling's 20"
      assert message =~ "max.memory 2Gi is held to 1Gi"
    end

    # #1013's second review: a failure after the quota is applied keeps saying it is clamped.
    test "a clamp is still said when the pull credential fails after the quota is applied" do
      mock_create(2, :ok)
      mock_apply(6, :ok)
      mock_retired()
      mock_pull_credential({:error, :timeout})

      result = run(:add, ephemeral(%{"type" => "ephemeral", "quota" => %{"pods" => "30"}}))

      assert %{"status" => "False", "reason" => "PullCredentialNotApplied"} = ready(result)
      assert %{"status" => "True", "reason" => "AboveCeiling"} = clamped(result)
    end

    test "within the ceiling are reported as applied" do
      mock_resources(self())

      result = run(:add, ephemeral(%{"type" => "ephemeral", "quota" => %{"pods" => "5"}}))

      assert %{"status" => "False", "reason" => "WithinCeiling"} = clamped(result)
    end

    # #1013's review: a CPU limit an older template gave is left out, which is no clamp, and its
    # CPU request kept.
    test "a CPU limit is left out and said so, and reported as no clamp" do
      mock_resources(self())

      spec = %{
        "type" => "ephemeral",
        "quota" => %{"pods" => "5"},
        "limits" => [
          %{
            "type" => "Container",
            "defaultRequest" => %{"memory" => "128Mi"},
            "default" => %{"cpu" => "500m", "memory" => "256Mi"}
          }
        ]
      }

      result = run(:add, ephemeral(spec))

      assert %{"status" => "True", "message" => message} = ready(result)
      assert message =~ "Left out: a container's default.cpu is not applied"
      assert %{"status" => "False"} = clamped(result)

      assert_received {"LimitRange",
                       %{"limits" => [%{"defaultRequest" => %{"cpu" => "500m"}} = item]}}

      refute Map.has_key?(item["default"], "cpu")
    end

    test "that are not quantities are refused, and nothing is made" do
      for spec <- [
            %{"type" => "ephemeral", "quota" => %{"pods" => "lots"}},
            %{"type" => "ephemeral", "quota" => "six"},
            %{"type" => "production", "quota" => %{"requests.memory" => "much"}},
            # Limits with no quota to hold them to are not taken for the chart's.
            %{"type" => "ephemeral", "limits" => []}
          ] do
        result = run(:add, ephemeral(spec))

        assert %{"status" => "False", "reason" => "QuotaRefused", "message" => message} =
                 ready(result),
               inspect(spec)

        assert message =~ "quota"
        # Nothing was applied on that pass, so nothing is said of a clamp.
        assert %{"status" => "Unknown", "reason" => "NotApplied"} = clamped(result)
      end
    end
  end

  # D-143: an environment that is not ephemeral may have a quota of its own, within
  # environments.ceiling, by default the chart's quota.
  describe "a production environment's own quota and limits (D-143)" do
    @describetag evidence: "D-143"

    defp production(spec),
      do: put_in(environment(3, finalizers: [@finalizer]), ["spec"], spec)

    test "is merged over the chart's, and its limits replace the chart's for what they name" do
      mock_resources(self())

      limits = [
        %{
          "type" => "Container",
          "defaultRequest" => %{"memory" => "128Mi"},
          "default" => %{"memory" => "256Mi"}
        }
      ]

      spec = %{"type" => "production", "quota" => %{"pods" => "8"}, "limits" => limits}
      result = run(:add, production(spec))

      assert %{"status" => "True"} = ready(result)

      assert_received {"ResourceQuota",
                       %{"hard" => %{"pods" => "8", "requests.memory" => "4Gi"} = hard}}

      assert hard["limits.ephemeral-storage"] == "20Gi"

      assert_received {"LimitRange",
                       %{
                         "limits" => [
                           %{
                             "defaultRequest" => %{
                               "memory" => "128Mi",
                               "cpu" => "100m",
                               "ephemeral-storage" => "64Mi"
                             },
                             "default" => %{"memory" => "256Mi"}
                           }
                         ]
                       }}

      assert %{"status" => "False"} = clamped(result)
    end

    test "without one, gets the chart's" do
      mock_resources(self())

      assert %{"status" => "True"} = ready(run(:add, production(%{"type" => "production"})))
      assert_received {"ResourceQuota", %{"hard" => %{"pods" => "20", "requests.cpu" => "2"}}}
    end

    test "above the ceiling is applied at the ceiling's values, and reported clamped" do
      mock_resources(self())

      spec = %{"type" => "production", "quota" => %{"requests.memory" => "16Gi"}}
      result = run(:add, production(spec))

      assert %{"status" => "True"} = ready(result)
      assert_received {"ResourceQuota", %{"hard" => %{"requests.memory" => "4Gi"}}}

      assert %{"status" => "True", "message" => message} = clamped(result)
      assert message =~ "requests.memory 16Gi is held to the ceiling's 4Gi"
    end
  end

  test "periodic reconciliation finds everything in place, and publishes no event" do
    mock_create(2, {:error, :already_exists})
    mock_namespace({:ok, our_namespace()})
    mock_apply(6, :ok)
    mock_retired()
    mock_no_pull_credential()

    result =
      run(
        :reconcile,
        environment(5, finalizers: [@finalizer], status: %{"observedGeneration" => 5})
      )

    assert %{"status" => "True", "reason" => "Realised"} = ready(result)
    assert events(result) == []
  end

  describe "without a pull credential" do
    test "a copy the operator made before is removed, so a credential taken away is not kept" do
      mock_create(2, :ok)
      mock_apply(6, :ok)
      mock_retired()
      mock_pull_credential({:ok, Environment.pull_secret("production", "{}")})
      mock_delete("Secret", "ehos-env-production", "ehos-pull", :ok)

      assert %{"status" => "True"} = ready(run(:add, environment(1, finalizers: [@finalizer])))
    end

    test "a Secret of that name the operator did not make is left alone" do
      mock_create(2, :ok)
      mock_apply(6, :ok)
      mock_retired()
      mock_pull_credential({:ok, %{"kind" => "Secret", "metadata" => %{"name" => "ehos-pull"}}})

      assert %{"status" => "True"} = ready(run(:add, environment(1, finalizers: [@finalizer])))
    end
  end

  test "a namespace of that name that is not this environment's is left alone" do
    mock_create({:error, :already_exists})
    mock_namespace({:ok, %{"metadata" => %{"name" => "ehos-env-production", "labels" => %{}}}})

    result = run(:add, environment(1, finalizers: [@finalizer]))

    assert %{"status" => "False", "reason" => "NamespaceTaken"} = ready(result)
    assert [%{reason: "NamespaceTaken", event_type: :Warning}] = events(result)
  end

  @tag evidence: "D-172"
  test "a namespace an earlier object of its name left is not taken over" do
    mock_create({:error, :already_exists})
    mock_namespace({:ok, our_namespace(of: "an-earlier-uid")})

    result = run(:add, environment(1, finalizers: [@finalizer]))

    assert %{"status" => "False", "reason" => "NamespaceTaken"} = ready(result)
  end

  @tag evidence: "D-172"
  test "a namespace made before the uid label is still the environment's" do
    mock_create({:error, :already_exists})

    mock_namespace(
      {:ok,
       update_in(
         our_namespace(),
         ["metadata", "labels"],
         &Map.delete(&1, "ehos.empowered.house/environment-uid")
       )}
    )

    mock_create(:ok)
    mock_apply(6, :ok)
    mock_retired()
    mock_no_pull_credential()

    assert %{"status" => "True"} = ready(run(:add, environment(1, finalizers: [@finalizer])))
  end

  # D-175: an environment an earlier release made keeps no rule that admits every pod to a utility
  # service's; one the operator cannot delete leaves it not ready.
  describe "the rule that admitted every pod to a utility service's" do
    test "is deleted once the rules that replace it are in place" do
      mock_create(2, :ok)
      mock_apply(6, :ok)
      mock_retired(:ok)
      mock_no_pull_credential()

      assert %{"status" => "True"} = ready(run(:add, environment(1, finalizers: [@finalizer])))
    end

    test "that cannot be deleted leaves the environment not ready, saying so" do
      mock_create(2, :ok)
      mock_apply(6, :ok)
      mock_retired({:error, :timeout})

      assert %{"status" => "False", "reason" => "NotApplied", "message" => message} =
               ready(run(:add, environment(1, finalizers: [@finalizer])))

      assert message =~ "ehos-admit-same-namespace-to-services"
    end
  end

  test "a namespace still being deleted is waited for" do
    mock_create({:error, :already_exists})
    mock_namespace({:ok, our_namespace(deleting: true)})

    result = run(:add, environment(1, finalizers: [@finalizer]))

    assert %{"status" => "False", "reason" => "NamespaceTerminating"} = ready(result)
  end

  test "a write refused until the new binding takes effect is asked again" do
    mock_create(2, :ok)
    mock_apply_forbidden_until_bound(self())
    mock_retired()
    mock_no_pull_credential()

    result = run(:add, environment(1, finalizers: [@finalizer]))

    assert %{"status" => "True"} = ready(result)
    assert {"LimitRange", "ehos-environment"} in made()
  end

  test "an admission policy's refusal is final, and is not asked again" do
    mock_create(2, :ok)

    mock_apply(
      {:error, {:forbidden, "ValidatingAdmissionPolicy 'x' with binding 'x' denied request: no"}}
    )

    result = run(:add, environment(1, finalizers: [@finalizer]))

    assert %{"reason" => "NotApplied", "message" => message} = ready(result)
    assert message =~ "denied request"
  end

  test "a write the API server refuses leaves the environment not ready, saying which" do
    mock_create(2, :ok)
    mock_apply({:error, {:invalid, "spec.limits: Invalid value"}})

    result = run(:modify, environment(2, finalizers: [@finalizer]))

    assert %{"status" => "False", "reason" => "NotApplied", "message" => message} = ready(result)
    assert message == "LimitRange ehos-environment: spec.limits: Invalid value"
  end

  test "a namespace the API server does not create is reported, and nothing else is tried" do
    mock_create({:error, :timeout})

    result = run(:add, environment(1, finalizers: [@finalizer]))

    assert %{"reason" => "NamespaceNotCreated", "message" => message} = ready(result)
    assert message =~ "did not answer in time"
  end

  test "a namespace that exists but cannot be read is reported" do
    mock_create({:error, :already_exists})
    mock_namespace({:error, :timeout})

    assert %{"reason" => "NamespaceUnreadable"} =
             ready(run(:add, environment(1, finalizers: [@finalizer])))
  end

  test "a RoleBinding the API server refuses is reported, and nothing more is written" do
    mock_create(:ok)
    mock_create({:error, {:forbidden, "denied request"}})

    assert %{"reason" => "RoleBindingNotCreated", "message" => "denied request"} =
             ready(run(:add, environment(1, finalizers: [@finalizer])))
  end

  test "a finalizer that cannot be added stops the environment before anything is made" do
    mock_put_finalizers([@finalizer], {:error, :conflict})

    result = run(:add, environment(1))

    assert %{"status" => "False", "reason" => "FinalizerNotAdded"} = ready(result)
  end

  test "does nothing for a generation it has already observed" do
    result =
      run(
        :modify,
        environment(2, finalizers: [@finalizer], status: %{"observedGeneration" => 2})
      )

    assert result.halted
    assert events(result) == []
  end

  # D-206 (#1949): once everything else is in place, the environment's account on the server for
  # events; an ephemeral one with no room for it waits, a production one does not.
  describe "its account for events (D-206)" do
    @describetag evidence: "D-206"

    setup do
      stub(Ehos.Operator.SettingsMock, :nats, fn -> Ehos.NatsSettings.settings() end)
      %{keys: Keys.new()}
    end

    test "is made, and the status this pass writes leaves its storage to its own writer", c do
      mock_resources(self())
      mock_account_keys(c.keys)
      mock_room({:ok, []})
      expect(KubeMock, :apply_status_as, fn _conn, _object, "ehos-operator-accounts" -> :ok end)
      mock_account_lookup(c.keys, {:ok, ""})

      expect(ConnectorMock, :request, fn _connection, "$SYS.REQ.CLAIMS.UPDATE", _jwt, 5_000 ->
        {:ok, ~s({"data":{"code":200}})}
      end)

      mock_deployments({:ok, []})

      result = run(:add, environment(3, finalizers: [@finalizer]))

      assert ready(result) |> Map.take(["status", "reason"]) == %{
               "status" => "True",
               "reason" => "Realised"
             }

      assert condition(result, "EventsAccount") |> Map.take(["status", "reason", "message"]) == %{
               "status" => "True",
               "reason" => "Made",
               "message" => "The environment's account on the server for events is in place."
             }

      refute Map.has_key?(status(result), "eventsAccountBytes")
    end

    test "that NATS does not take leaves the environment ready, and says so", c do
      mock_resources(self())
      mock_account_keys(c.keys)
      mock_account_lookup(c.keys, {:error, :not_connected})

      recorded =
        put_in(environment(3, finalizers: [@finalizer]), ["status"], %{
          "eventsAccountBytes" => 5 * 1_073_741_824 + 4_194_304
        })

      result = run(:add, recorded)

      assert ready(result) |> Map.take(["status", "reason"]) == %{
               "status" => "True",
               "reason" => "Realised"
             }

      assert condition(result, "EventsAccount") |> Map.take(["status", "reason", "message"]) == %{
               "status" => "False",
               "reason" => "NotMade",
               "message" =>
                 "The environment's account for events is not made: the operator is not " <>
                   "connected to NATS. The operator tries again."
             }

      refute Map.has_key?(status(result), "eventsAccountBytes")
    end

    test "that does not fit leaves an ephemeral environment not ready, saying why", c do
      stub(Ehos.Operator.SettingsMock, :nats, fn ->
        Ehos.NatsSettings.settings(%{store_bytes: 1_073_741_824})
      end)

      mock_resources(self())
      mock_keys(c.keys)

      mock_room(
        {:ok, [%{"metadata" => %{"uid" => "another"}, "status" => %{"eventsAccountBytes" => 1}}]}
      )

      result =
        run(
          :add,
          put_in(environment(3, finalizers: [@finalizer]), ["spec"], %{"type" => "ephemeral"})
        )

      assert %{"status" => "False", "reason" => "NoRoomForEvents", "message" => message} =
               ready(result)

      assert message ==
               "The server for events has no room for this environment's account: it needs " <>
                 "2052 MiB, and the accounts of the other environments hold 0 of 1024 MiB. " <>
                 "It is made once another environment is removed."

      assert condition(result, "EventsAccount") |> Map.take(["status", "reason", "message"]) ==
               %{"status" => "False", "reason" => "NoRoom", "message" => message}
    end

    test "that does not fit leaves a production environment ready, saying why", c do
      stub(Ehos.Operator.SettingsMock, :nats, fn ->
        Ehos.NatsSettings.settings(%{store_bytes: 1_073_741_824})
      end)

      mock_resources(self())
      mock_keys(c.keys)
      mock_room({:ok, []})

      result = run(:add, environment(3, finalizers: [@finalizer]))

      assert ready(result) |> Map.take(["status", "reason"]) == %{
               "status" => "True",
               "reason" => "Realised"
             }

      assert %{"status" => "False", "reason" => "NoRoom"} = condition(result, "EventsAccount")
    end

    # #1954: its streams and consumers, once its account is in place.
    test "makes its streams and records them, saying what is in place", c do
      account = mock_with_account(c.keys, %{})

      mock_deployments({:ok,
       [
         deployment("billing", %{"publishes" => [%{"name" => @invoices, "fields" => ["id"]}]}),
         deployment("office", %{
           "subscribes" => [%{"name" => @invoices, "consumers" => ["office.ledger:inbox:a"]}]
         }),
         # Another environment's, which carries this one's label by mistake.
         put_in(
           deployment("shop", %{"publishes" => [%{"name" => "shop.x.v1", "fields" => []}]}),
           ["spec", "environment"],
           "staging"
         )
       ]})

      result = run(:add, environment(3, finalizers: [@finalizer], status: @account))

      assert ready(result)["status"] == "True"
      assert status(result)["eventsStreams"] == ["billing"]
      refute Map.has_key?(status(result), "eventsStreamsLost")

      assert condition(result, "EventsStreams") |> Map.take(["status", "reason", "message"]) == %{
               "status" => "True",
               "reason" => "Made",
               "message" => "1 stream and 1 durable consumer are in place."
             }

      assert Map.keys(FakeJetStream.streams(account)) == [
               "EHOS_PARKED",
               "EHOS_PARKING",
               "billing"
             ]

      assert [%{reason: "Realised"}] = events(result)
    end

    # #2107: how each durable consumer takes its messages, where the environment's other problems
    # show.
    test "records how each durable consumer takes its messages", c do
      mock_with_account(c.keys, %{"billing" => {@billing, [@ledger_name]}})
      mock_ledger()

      result = run(:reconcile, environment(3, finalizers: [@finalizer], status: @account))

      assert status(result)["eventsDelivery"] == [
               %{
                 "consumer" => @ledger_name,
                 "application" => "office",
                 "event" => @invoices,
                 "engineConsumer" => @ledger,
                 "waiting" => 0,
                 "unacknowledged" => 0,
                 "redelivered" => 0,
                 "ackFloor" => 0,
                 "floor" => 0,
                 "problems" => []
               }
             ]

      assert condition(result, "EventsDelivery") |> Map.take(["status", "reason", "message"]) ==
               %{
                 "status" => "True",
                 "reason" => "Delivering",
                 "message" => "1 durable consumer takes its messages."
               }

      assert events(result) == []
    end

    # D-216: what a subscriber did not take is parked, where the environment's other problems show.
    test "records a message it parked, says so, with a warning event", c do
      [parking, parked] = Parking.configs(1_073_741_824)

      advisory =
        Jason.encode!(%{
          "stream" => "billing",
          "consumer" => @ledger_name,
          "stream_seq" => 5,
          "deliveries" => 10
        })

      mock_with_account(
        c.keys,
        %{
          "billing" => {@billing, [@ledger_name]},
          "EHOS_PARKING" => {parking, []},
          "EHOS_PARKED" => {parked, []}
        },
        messages: %{
          "billing" => [{5, @invoices, "{}", [{"Nats-Msg-Id", "event-5"}]}],
          "EHOS_PARKING" => [
            {1, "$JS.EVENT.ADVISORY.CONSUMER.MAX_DELIVERIES.billing.x", advisory, []}
          ]
        }
      )

      mock_ledger()

      result = run(:reconcile, environment(3, finalizers: [@finalizer], status: @account))

      assert %{"count" => 1, "readTo" => 1, "messages" => [entry]} =
               status(result)["eventsParked"]

      assert %{"id" => "event-5", "application" => "office", "deliveries" => 10} = entry

      assert condition(result, "EventsParked") |> Map.take(["status", "reason", "message"]) == %{
               "status" => "False",
               "reason" => "Parked",
               "message" =>
                 "1 message parked: deliver it again once the subscriber takes it, or drop it."
             }

      message =
        "office did not take #{@invoices} event-5 through #{@ledger} after 10 deliveries: it " <>
          "is parked."

      assert [%{reason: "EventsParked", event_type: :Warning, message: ^message}] =
               events(result)
    end

    # #2124: a relay's reset would only publish again a message NATS cannot keep a copy of.
    test "says why a message too large to park was lost, without the advice to reset the relay",
         c do
      [parking, parked] = Parking.configs(1_073_741_824)

      advisory =
        Jason.encode!(%{
          "stream" => "billing",
          "consumer" => @ledger_name,
          "stream_seq" => 5,
          "deliveries" => 10
        })

      mock_with_account(
        c.keys,
        %{
          "billing" => {@billing, [@ledger_name]},
          "EHOS_PARKING" => {parking, []},
          "EHOS_PARKED" => {parked, []}
        },
        messages: %{
          "billing" => [{5, @invoices, String.duplicate("x", 64), [{"Nats-Msg-Id", "event-5"}]}],
          "EHOS_PARKING" => [
            {1, "$JS.EVENT.ADVISORY.CONSUMER.MAX_DELIVERIES.billing.x", advisory, []}
          ]
        },
        max_payload: 32
      )

      mock_ledger()

      result = run(:reconcile, environment(3, finalizers: [@finalizer], status: @account))

      assert %{"lost" => [%{"reason" => "the message is larger than NATS takes"}]} =
               status(result)["eventsParked"]

      assert condition(result, "EventsParked") |> Map.take(["status", "reason", "message"]) == %{
               "status" => "False",
               "reason" => "Lost",
               "message" =>
                 "NATS did not keep the copy of 1 message: the list of lost messages gives the " <>
                   "reason."
             }
    end

    test "names the messages it parked in a warning that fits an event's note, whatever the names",
         c do
      [parking, parked] = Parking.configs(1_073_741_824)
      event = "billing." <> String.duplicate("e", 200) <> ".v1"
      engine = "office." <> String.duplicate("c", 200) <> ":inbox:invoices"
      name = Streams.consumer_name("office", event, engine)

      advisories =
        for seq <- 1..4 do
          data = %{
            "stream" => "billing",
            "consumer" => name,
            "stream_seq" => seq,
            "deliveries" => 10
          }

          {seq, "$JS.EVENT.ADVISORY.CONSUMER.MAX_DELIVERIES.billing.x", Jason.encode!(data), []}
        end

      mock_with_account(
        c.keys,
        %{
          "billing" => {@billing, [name]},
          "EHOS_PARKING" => {parking, []},
          "EHOS_PARKED" => {parked, []}
        },
        messages: %{
          "billing" =>
            for(
              seq <- 1..4,
              do: {seq, event, "{}", [{"Nats-Msg-Id", String.duplicate("i", 200) <> "#{seq}"}]}
            ),
          "EHOS_PARKING" => advisories
        }
      )

      mock_deployments(
        {:ok,
         [
           deployment("billing", %{"publishes" => [%{"name" => event, "fields" => ["id"]}]}),
           deployment("office", %{"subscribes" => [%{"name" => event, "consumers" => [engine]}]})
         ]}
      )

      result = run(:reconcile, environment(3, finalizers: [@finalizer], status: @account))

      assert %{"count" => 4} = status(result)["eventsParked"]
      assert [%{reason: "EventsParked", message: message}] = events(result)
      assert byte_size(message) <= 1024
      assert length(String.split(message, ": it is parked.")) == 4
      assert message =~ "1 more message parked."
    end

    test "says nothing is parked once the parking streams went with the last publisher, and keeps the requests done",
         c do
      [parking, parked] = Parking.configs(1_073_741_824)

      mock_with_account(c.keys, %{
        "EHOS_PARKING" => {parking, []},
        "EHOS_PARKED" => {parked, []}
      })

      mock_deployments({:ok, []})

      status =
        Map.put(@account, "eventsParked", %{"count" => 0, "full" => false, "unseen" => 0})

      request = %{"id" => "r-1", "action" => "drop", "consumer" => @ledger_name}

      resource =
        environment(3, finalizers: [@finalizer], status: status)
        |> put_in(["spec", "eventsParkedRequests"], [request])

      result = run(:reconcile, resource)

      # The requests stay done, should a publisher come back; no count, so later passes skip it.
      assert status(result)["eventsParked"] == %{"handled" => ["r-1"]}

      assert %{"status" => "True", "reason" => "NothingParked"} =
               condition(result, "EventsParked")
    end

    test "says which consumer is stuck, with a warning event when it first is", c do
      waiting = %{
        "num_pending" => 2,
        "num_ack_pending" => 1,
        "num_redelivered" => 1,
        "ack_floor" => %{"consumer_seq" => 4, "stream_seq" => 6}
      }

      mock_with_account(c.keys, %{"billing" => {@billing, [@ledger_name]}},
        consumer_info: %{{"billing", @ledger_name} => waiting}
      )

      mock_ledger()

      # The pass reads the system's clock: the floor stood where it is 10 minutes before.
      since =
        DateTime.utc_now()
        |> DateTime.add(-600)
        |> DateTime.truncate(:second)
        |> DateTime.to_iso8601()

      before = %{
        "consumer" => @ledger_name,
        "application" => "office",
        "event" => @invoices,
        "engineConsumer" => @ledger,
        "waiting" => 2,
        "unacknowledged" => 1,
        "redelivered" => 1,
        "ackFloor" => 4,
        "floor" => 6,
        "since" => since,
        "problems" => []
      }

      status = Map.put(@account, "eventsDelivery", [before])
      result = run(:reconcile, environment(3, finalizers: [@finalizer], status: status))

      assert status(result)["eventsDelivery"] == [Map.put(before, "problems", ["stuck"])]

      stuck = "Its oldest message waits for an acknowledgement for 5 minutes or more."

      message =
        "office takes #{@invoices} through #{@ledger}: 2 waiting, 1 not acknowledged, 1 " <>
          "delivered again. The oldest message not acknowledged waits since #{since}. " <> stuck

      assert condition(result, "EventsDelivery") |> Map.take(["status", "reason", "message"]) ==
               %{"status" => "False", "reason" => "Stuck", "message" => message}

      announced = "office takes #{@invoices} through #{@ledger}: " <> stuck

      assert [%{reason: "EventsStuck", event_type: :Warning, message: ^announced}] =
               events(result)

      # Stuck still on the next pass: in the status, with no new event.
      mock_with_account(c.keys, %{"billing" => {@billing, [@ledger_name]}},
        consumer_info: %{{"billing", @ledger_name} => waiting}
      )

      mock_ledger()

      again = Map.put(@account, "eventsDelivery", status(result)["eventsDelivery"])

      assert events(run(:reconcile, environment(3, finalizers: [@finalizer], status: again))) ==
               []
    end

    # The API server refuses an event's note over 1 kB: long names are cut, so each problem the
    # warning names keeps its sentence.
    test "names each new problem in a warning that fits an event's note, whatever the names", c do
      event = "billing." <> String.duplicate("e", 200) <> ".v1"
      engine = "office." <> String.duplicate("c", 200) <> ":inbox:invoices"
      name = Streams.consumer_name("office", event, engine)

      waiting = %{
        "num_pending" => 2,
        "num_ack_pending" => 1,
        "num_redelivered" => 0,
        "ack_floor" => %{"consumer_seq" => 4, "stream_seq" => 6}
      }

      mock_with_account(c.keys, %{"billing" => {@billing, [name]}},
        consumer_info: %{{"billing", name} => waiting}
      )

      mock_deployments(
        {:ok,
         [
           deployment("billing", %{"publishes" => [%{"name" => event, "fields" => ["id"]}]}),
           deployment("office", %{"subscribes" => [%{"name" => event, "consumers" => [engine]}]})
         ]}
      )

      # Its oldest message waited past the stream's maximum age of 7 days.
      since =
        DateTime.utc_now()
        |> DateTime.add(-604_860)
        |> DateTime.truncate(:second)
        |> DateTime.to_iso8601()

      before = %{
        "consumer" => name,
        "application" => "office",
        "event" => event,
        "engineConsumer" => engine,
        "waiting" => 2,
        "unacknowledged" => 1,
        "redelivered" => 0,
        "ackFloor" => 4,
        "floor" => 6,
        "since" => since,
        "problems" => []
      }

      status = Map.put(@account, "eventsDelivery", [before])
      result = run(:reconcile, environment(3, finalizers: [@finalizer], status: status))

      assert [%{"problems" => ~w(missed atRisk stuck)}] = status(result)["eventsDelivery"]
      assert [%{reason: "EventsMissed", message: message}] = events(result)
      assert byte_size(message) <= 1024

      cut =
        "office takes billing.#{String.duplicate("e", 37)}... through office.#{String.duplicate("c", 38)}...: "

      assert [_, "By " <> _, "The stream drops" <> _, "Its oldest message waits" <> _] =
               String.split(message, cut)
    end

    test "says when NATS did not say how a consumer takes its messages", c do
      mock_with_account(c.keys, %{"billing" => {@billing, [@ledger_name]}},
        refuse: "$JS.API.CONSUMER.INFO."
      )

      # office also takes orders, which nothing publishes any more.
      orders = "shop.order_placed.v1"

      mock_deployments(
        {:ok,
         [
           deployment("billing", %{"publishes" => [%{"name" => @invoices, "fields" => ["id"]}]}),
           deployment("office", %{
             "subscribes" => [
               %{"name" => @invoices, "consumers" => [@ledger]},
               %{"name" => orders, "consumers" => ["office.ledger:inbox:orders"]}
             ]
           })
         ]}
      )

      # What the pass before read of it stays, with when its problem began.
      recorded = %{
        "consumer" => @ledger_name,
        "application" => "office",
        "event" => @invoices,
        "engineConsumer" => @ledger,
        "waiting" => 2,
        "unacknowledged" => 0,
        "redelivered" => 0,
        "ackFloor" => 4,
        "floor" => 6,
        "since" => "2026-12-04T10:00:00Z",
        "problems" => ["stuck"]
      }

      # A consumer no application wants any more, and one whose publisher is gone, keep nothing.
      gone = %{recorded | "consumer" => "gone", "problems" => ["missed"]}

      unpublished = %{
        recorded
        | "consumer" => Streams.consumer_name("office", orders, "office.ledger:inbox:orders"),
          "event" => orders
      }

      status = Map.put(@account, "eventsDelivery", [recorded, gone, unpublished])
      result = run(:reconcile, environment(3, finalizers: [@finalizer], status: status))

      assert status(result)["eventsDelivery"] == [recorded]

      # The problem recorded before, and that this pass did not read it.
      assert condition(result, "EventsDelivery") |> Map.take(["status", "reason", "message"]) ==
               %{
                 "status" => "False",
                 "reason" => "Stuck",
                 "message" =>
                   "office takes #{@invoices} through #{@ledger}: 2 waiting, 0 not acknowledged, " <>
                     "0 delivered again. The oldest message not acknowledged waits since " <>
                     "2026-12-04T10:00:00Z. Its oldest message waits for an acknowledgement for " <>
                     "5 minutes or more. The operator did not read how every durable consumer " <>
                     "takes its messages: NATS did not say what the consumer #{@ledger_name} of " <>
                     "billing holds: insufficient resources. It reads them again on its next pass."
               }

      assert events(result) == []

      # With no problem recorded, the condition says the consumers were not read.
      mock_with_account(c.keys, %{"billing" => {@billing, [@ledger_name]}},
        refuse: "$JS.API.CONSUMER.INFO."
      )

      mock_ledger()

      result = run(:reconcile, environment(3, finalizers: [@finalizer], status: @account))

      assert status(result)["eventsDelivery"] == []

      assert condition(result, "EventsDelivery") |> Map.take(["status", "reason", "message"]) ==
               %{
                 "status" => "Unknown",
                 "reason" => "NotRead",
                 "message" =>
                   "The operator did not read how every durable consumer takes its messages: " <>
                     "NATS did not say what the consumer #{@ledger_name} of billing holds: " <>
                     "insufficient resources. It reads them again on its next pass."
               }
    end

    # #2297: what the status recorded of a consumer the pass made again is another consumer's, and
    # sets the room a copy delivered again takes: it goes, though the pass did not read the new one.
    test "keeps no record of a consumer the pass made, though it did not read it", c do
      mock_with_account(c.keys, %{"billing" => {@billing, []}}, refuse: "$JS.API.CONSUMER.INFO.")
      mock_ledger()

      recorded = %{
        "consumer" => @ledger_name,
        "application" => "office",
        "event" => @invoices,
        "engineConsumer" => @ledger,
        "waiting" => 0,
        "unacknowledged" => 0,
        "redelivered" => 0,
        "ackFloor" => 900,
        "floor" => 1_000,
        "problems" => []
      }

      status = Map.put(@account, "eventsDelivery", [recorded])
      result = run(:reconcile, environment(3, finalizers: [@finalizer], status: status))

      assert status(result)["eventsDelivery"] == []
    end

    # #2299: a consumer NATS did not make keeps the time the operator first wanted it, from which
    # it starts once made; a pass that reaches no NATS keeps what was recorded.
    test "records since when it wants a consumer NATS did not make, and keeps it", c do
      mock_with_account(c.keys, %{"billing" => {@billing, []}}, max_consumers: 0)
      mock_ledger()

      # A consumer no grant names any more is not waited for.
      gone = [%{"consumer" => "office_sgone", "since" => "2026-11-28T11:40:00Z"}]
      status = Map.put(@account, "eventsAwaited", gone)
      result = run(:reconcile, environment(3, finalizers: [@finalizer], status: status))

      assert [%{"consumer" => @ledger_name, "since" => since}] = status(result)["eventsAwaited"]
      assert {:ok, since, 0} = DateTime.from_iso8601(since)
      assert DateTime.diff(DateTime.utc_now(), since) in 0..60
    end

    # #2316: grants that name more consumers than the status has room for keep the times of those
    # that waited longest, and the status says how many have none.
    test "records the times of the consumers that waited longest, and says how many it cannot",
         c do
      mock_with_account(c.keys, %{"billing" => {@billing, []}}, max_consumers: 0)

      events = for n <- 1..13, do: "billing.event_#{n}.v1"
      consumers = for n <- 1..20, do: "office.ledger:inbox:c#{n}"

      mock_deployments(
        {:ok,
         [
           deployment("billing", %{
             "publishes" => Enum.map(events, &%{"name" => &1, "fields" => ["id"]})
           }),
           deployment("office", %{
             "subscribes" => Enum.map(events, &%{"name" => &1, "consumers" => consumers})
           })
         ]}
      )

      # The last by name, but waited for longest.
      last = Streams.consumer_name("office", "billing.event_9.v1", "office.ledger:inbox:c9")
      earliest = %{"consumer" => last, "since" => "2026-11-28T11:40:00Z"}
      status = Map.put(@account, "eventsAwaited", [earliest])
      result = run(:reconcile, environment(3, finalizers: [@finalizer], status: status))

      # The one recorded first, then the others by name: the last 4 of them have no room.
      named =
        for event <- events,
            consumer <- consumers,
            do: Streams.consumer_name("office", event, consumer)

      kept = [last | Enum.take(Enum.sort(named -- [last]), 255)]
      awaited = status(result)["eventsAwaited"]
      assert Enum.map(awaited, & &1["consumer"]) == kept

      assert hd(awaited) ==
               Map.merge(earliest, %{"deployment" => "office-uid", "generation" => 1})

      assert condition(result, "EventsStreams")["message"] =~
               "The operator has not made or found 260 consumers yet, and tries again at the " <>
                 "next pass. The status has no room to record since when it wants 4 of them: " <>
                 "each starts 5 minutes before the pass that makes it."
    end

    test "keeps the consumers it waits for through a pass that could not reach NATS", c do
      mock_with_account(c.keys, %{"billing" => {@billing, []}})
      expect(ConnectorMock, :connect, fn _settings -> {:error, :econnrefused} end)
      mock_ledger()

      awaited = [%{"consumer" => @ledger_name, "since" => "2026-11-28T11:40:00Z"}]
      status = Map.put(@account, "eventsAwaited", awaited)
      result = run(:reconcile, environment(3, finalizers: [@finalizer], status: status))

      assert status(result)["eventsAwaited"] == awaited
    end

    # A pass that reaches no NATS cannot tell which consumers are in place: it keeps every record,
    # names the gravest problem first and says that it read none.
    test "keeps every record through a pass that could not reach NATS", c do
      mock_with_account(c.keys, %{"billing" => {@billing, [@ledger_name]}})
      expect(ConnectorMock, :connect, fn _settings -> {:error, :econnrefused} end)
      mock_ledger()

      record = fn consumer, problems, fields ->
        Map.merge(
          %{
            "consumer" => consumer,
            "application" => "office",
            "event" => @invoices,
            "engineConsumer" => "office.#{consumer}:inbox:invoices",
            "waiting" => 1,
            "unacknowledged" => 0,
            "redelivered" => 0,
            "ackFloor" => 4,
            "floor" => 6,
            "problems" => problems
          },
          fields
        )
      end

      recorded = [
        record.("a", ["atRisk"], %{"since" => "2026-12-04T10:00:00Z"}),
        record.("b", ["blocked"], %{}),
        record.("c", ["missed"], %{"missedAt" => "2026-12-04T09:00:00Z"}),
        record.("d", ["stuck"], %{"since" => "2026-12-04T10:00:00Z"})
      ]

      status = Map.put(@account, "eventsDelivery", recorded)
      result = run(:reconcile, environment(3, finalizers: [@finalizer], status: status))

      assert status(result)["eventsDelivery"] == recorded
      assert events(result) == []

      assert condition(result, "EventsDelivery") |> Map.take(["status", "reason", "message"]) ==
               %{
                 "status" => "False",
                 "reason" => "Missed",
                 "message" =>
                   "office takes #{@invoices} through office.c:inbox:invoices: 1 waiting, 0 not " <>
                     "acknowledged, 0 delivered again. By 2026-12-04T09:00:00Z, the stream had " <>
                     "dropped a message that it did not acknowledge: reset the relay of the " <>
                     "publisher, so that it publishes its log again. office takes #{@invoices} " <>
                     "through office.b:inbox:invoices: 1 waiting, 0 not acknowledged, 0 delivered " <>
                     "again. It delivers nothing more until the subscriber acknowledges a message. " <>
                     "office takes #{@invoices} through office.a:inbox:invoices: 1 waiting, 0 not " <>
                     "acknowledged, 0 delivered again. The oldest message not acknowledged waits " <>
                     "since 2026-12-04T10:00:00Z. The stream drops a message that it did not " <>
                     "acknowledge soon, at its limits. 1 more consumer has a problem. The operator " <>
                     "did not read how every durable consumer takes its messages: cannot connect " <>
                     "to NATS as the account. It reads them again on its next pass."
               }
    end

    test "makes again a stream the server lost, and records whose it was, with an event", c do
      mock_with_account(c.keys, %{})

      mock_deployments(
        {:ok,
         [deployment("billing", %{"publishes" => [%{"name" => @invoices, "fields" => ["id"]}]})]}
      )

      recorded =
        environment(3,
          finalizers: [@finalizer],
          status: Map.put(@account, "eventsStreams", ["billing", "shop"])
        )

      result = run(:reconcile, recorded)

      assert [%{"stream" => "billing", "at" => at}] = status(result)["eventsStreamsLost"]
      assert status(result)["eventsStreams"] == ["billing"]

      assert condition(result, "EventsStreams")["message"] ==
               "1 stream and 0 durable consumers are in place. The server lost the stream of " <>
                 "billing at #{at}, which the operator makes again: reset those publishers' " <>
                 "relays, so they publish their logs again."

      assert [%{reason: "StreamsLost", event_type: :Warning, message: message}] = events(result)

      assert message ==
               "The server for events lost the stream of billing, which the operator makes " <>
                 "again: reset those publishers' relays, so they publish their logs again."
    end

    test "keeps a loss recorded while its stream is there, and drops it with the stream", c do
      mock_with_account(c.keys, %{
        "billing" => {%{"max_age" => 604_800_000_000_000, "max_bytes" => 1_073_741_824}, []}
      })

      mock_deployments(
        {:ok, [deployment("billing", %{"publishes" => [%{"name" => @invoices, "fields" => []}]})]}
      )

      lost = [
        %{"stream" => "billing", "at" => "2026-11-27T10:00:00Z"},
        %{"stream" => "shop", "at" => "2026-11-27T10:00:00Z"}
      ]

      result =
        run(
          :reconcile,
          environment(3,
            finalizers: [@finalizer],
            status:
              Map.merge(@account, %{"eventsStreams" => ["billing"], "eventsStreamsLost" => lost})
          )
        )

      assert status(result)["eventsStreamsLost"] == [hd(lost)]
      assert events(result) == []
    end

    test "streams NATS does not make leave the environment ready, and say so", c do
      mock_with_account(c.keys, %{}, refuse: "$JS.API.STREAM.CREATE")

      mock_deployments(
        {:ok,
         [deployment("billing", %{"publishes" => [%{"name" => @invoices, "fields" => ["id"]}]})]}
      )

      result = run(:add, environment(3, finalizers: [@finalizer], status: @account))

      assert ready(result)["status"] == "True"
      assert status(result)["eventsStreams"] == []

      assert condition(result, "EventsStreams") |> Map.take(["status", "reason", "message"]) == %{
               "status" => "False",
               "reason" => "NotMade",
               "message" =>
                 "The environment's streams for events are not all made: NATS did not make the " <>
                   "stream billing: insufficient resources; NATS did not make the stream " <>
                   "EHOS_PARKING: insufficient resources; NATS did not make the stream " <>
                   "EHOS_PARKED: insufficient resources. The operator tries again. 0 streams " <>
                   "and 0 durable consumers are in place."
             }
    end

    # #1954's review: a loss stays recorded until its stream is made again, also through passes
    # that NATS refuses it.
    test "keeps a loss recorded while its stream is not made again", c do
      mock_with_account(c.keys, %{}, refuse: "$JS.API.STREAM.CREATE")

      mock_deployments(
        {:ok, [deployment("billing", %{"publishes" => [%{"name" => @invoices, "fields" => []}]})]}
      )

      lost = [%{"stream" => "billing", "at" => "2026-11-27T10:00:00Z"}]

      result =
        run(
          :reconcile,
          environment(3,
            finalizers: [@finalizer],
            status: Map.merge(@account, %{"eventsStreams" => [], "eventsStreamsLost" => lost})
          )
        )

      assert status(result)["eventsStreamsLost"] == lost
      assert events(result) == []
    end

    test "are not asked for while its account is not made", c do
      mock_resources(self())
      mock_account_keys(c.keys)
      mock_account_lookup(c.keys, {:error, :not_connected})

      result =
        run(
          :add,
          environment(3,
            finalizers: [@finalizer],
            status: %{
              "eventsAccountBytes" => 5 * 1_073_741_824 + 4_194_304,
              "eventsStreams" => ["billing"]
            }
          )
        )

      assert status(result)["eventsStreams"] == ["billing"]
      assert condition(result, "EventsStreams") == nil
    end

    test "goes before it is let go, when the namespace of its name is another's", c do
      deleted = environment(2, finalizers: [@finalizer], deleting: true)
      mock_namespace({:ok, our_namespace(of: "a-later-uid")})
      mock_keys(c.keys)
      mock_account_lookup(c.keys, {:ok, ""})
      mock_put_finalizers([], :ok)

      assert run(:modify, deleted).halted
    end

    test "goes once a removed environment's namespace is gone, before it is let go", c do
      deleted = environment(2, finalizers: [@finalizer], deleting: true)

      for answer <- [{:error, :timeout}, {:ok, ""}] do
        mock_namespace({:error, :not_found})
        mock_deployments({:ok, []})
        mock_addresses("Ingress", @left, {:ok, []})
        mock_addresses("Service", @left, {:ok, []})
        mock_keys(c.keys)
        mock_account_lookup(c.keys, answer)
      end

      assert run(:reconcile, deleted).halted
      mock_put_finalizers([], :ok)
      assert run(:reconcile, deleted).halted
    end
  end

  describe "a deleted environment" do
    test "has its namespace deleted, and keeps its finalizer until the namespace is gone" do
      mock_namespace({:ok, our_namespace()})
      # Another environment's deployment does not hold this one's namespace.
      mock_deployments({:ok, [%{"spec" => %{"environment" => "staging"}}]})

      mock_addresses(
        "Ingress",
        @addresses,
        {:ok, [%{"metadata" => %{"name" => "ehos-address-left"}}]}
      )

      mock_addresses(
        "Service",
        @addresses,
        {:ok, [%{"metadata" => %{"name" => "ehos-address-left"}}]}
      )

      mock_deletes(2, self())
      mock_namespace_deleted(self())

      result = run(:modify, environment(2, finalizers: [@finalizer], deleting: true))

      assert result.halted
      assert events(result) == []

      assert_received {:deleted, "Ingress", "ehos-addresses", "ehos-address-left"}
      assert_received {:deleted, "Service", "ehos-addresses", "ehos-address-left"}
      assert_received {:deleted, "Namespace", nil, "ehos-env-production"}
    end

    test "keeps its namespace while its addresses cannot be listed or removed" do
      mock_namespace(2, {:ok, our_namespace()})
      mock_deployments({:ok, []})
      mock_addresses("Ingress", @addresses, {:error, :timeout})
      mock_deployments({:ok, []})

      mock_addresses(
        "Ingress",
        @addresses,
        {:ok, [%{"metadata" => %{"name" => "ehos-address-left"}}]}
      )

      mock_delete("Ingress", "ehos-addresses", "ehos-address-left", {:error, {:forbidden, "no"}})

      deleted = environment(2, finalizers: [@finalizer], deleting: true)

      for _attempt <- 1..2, do: assert(run(:reconcile, deleted).halted)
    end

    @tag evidence: "D-100"
    test "keeps its namespace while a deployment there is still being removed" do
      mock_namespace({:ok, our_namespace()})
      mock_deployments({:ok, [%{"spec" => %{"environment" => "production"}}]})

      result = run(:reconcile, environment(2, finalizers: [@finalizer], deleting: true))

      assert result.halted
      assert events(result) == []
    end

    test "keeps its namespace when its deployments cannot be listed" do
      mock_namespace({:ok, our_namespace()})
      mock_deployments({:error, :timeout})

      assert run(:reconcile, environment(2, finalizers: [@finalizer], deleting: true)).halted
    end

    test "waits while its namespace is being deleted" do
      mock_namespace({:ok, our_namespace(deleting: true)})

      result = run(:reconcile, environment(2, finalizers: [@finalizer], deleting: true))

      assert result.halted
      assert events(result) == []
    end

    test "is let go once its namespace is gone, keeping anyone else's finalizers" do
      # D-117: what was left in ehos-addresses goes first, found by the environment's name alone,
      # since its namespace, whose uid names them, is gone.
      mock_namespace({:error, :not_found})
      mock_deployments({:ok, []})
      mock_addresses("Ingress", @left, {:ok, [%{"metadata" => %{"name" => "ehos-address-left"}}]})
      mock_delete("Ingress", "ehos-addresses", "ehos-address-left", :ok)
      mock_addresses("Service", @left, {:ok, []})
      mock_put_finalizers(["example.com/other"], :ok)

      result =
        run(
          :reconcile,
          environment(2, finalizers: ["example.com/other", @finalizer], deleting: true)
        )

      assert result.halted
    end

    @tag evidence: "D-172"
    test "never deletes the namespace of another object of its name, and is let go" do
      mock_namespace({:ok, our_namespace(of: "a-later-uid")})
      mock_put_finalizers([], :ok)

      assert run(:modify, environment(2, finalizers: [@finalizer], deleting: true)).halted
    end

    test "never deletes a namespace it did not make" do
      mock_namespace({:ok, %{"metadata" => %{"name" => "ehos-env-production", "labels" => %{}}}})
      mock_put_finalizers([], :ok)

      assert run(:modify, environment(2, finalizers: [@finalizer], deleting: true)).halted
    end

    test "keeps its finalizer when the namespace cannot be read, deleted, or the finalizer removed" do
      mock_namespace({:error, :timeout})
      mock_namespace({:ok, our_namespace()})
      mock_deployments({:ok, []})
      mock_no_addresses(@addresses)
      mock_namespace_deleted(self(), {:error, {:forbidden, "no"}})
      mock_namespace({:error, :not_found})
      mock_deployments({:ok, []})
      mock_no_addresses(@left)
      mock_put_finalizers([], {:error, :conflict})

      deleted = environment(2, finalizers: [@finalizer], deleting: true)

      for _attempt <- 1..3 do
        result = run(:reconcile, deleted)
        assert result.halted
        assert events(result) == []
      end
    end

    test "without the operator's finalizer is not touched" do
      result = run(:modify, environment(2, finalizers: ["example.com/other"], deleting: true))

      assert result.halted
      assert events(result) == []
    end

    test "that is gone writes no condition and publishes no event" do
      mock_namespace({:error, :not_found})

      result = run(:delete, environment(4))

      assert events(result) == []
      refute Map.has_key?(status(result) || %{}, "conditions")
    end
  end

  # #1058: an environment removed while the operator was still making it had no finalizer left to
  # hold it, and its namespace stayed with nothing to delete it.
  describe "an environment deleted without its finalizer (D-172)" do
    @describetag evidence: "D-172"

    test "has the namespace its pass made deleted, with its addresses" do
      mock_finalizer_added()
      mock_realised(self())
      assert %{"status" => "True"} = ready(run(:add, environment(3, type: "ephemeral")))

      mock_namespace({:ok, our_namespace(type: "ephemeral")})
      mock_object({:error, :not_found})
      mock_deployments({:ok, []})

      mock_addresses(
        "Ingress",
        @addresses,
        {:ok, [%{"metadata" => %{"name" => "ehos-address-left"}}]}
      )

      mock_addresses("Service", @addresses, {:ok, []})
      mock_deletes(1, self())
      mock_namespace_deleted(self())

      result = run(:delete, environment(3, type: "ephemeral"))

      assert events(result) == []
      assert_received {:deleted, "Ingress", "ehos-addresses", "ehos-address-left"}
      assert_received {:deleted, "Namespace", nil, "ehos-env-production"}
    end

    test "leaves the namespace of another object of its name" do
      mock_namespace({:ok, our_namespace(of: "a-later-uid", type: "ephemeral")})

      assert events(run(:delete, environment(3, type: "ephemeral"))) == []
    end

    test "leaves the namespace while a deployment still names the environment" do
      mock_namespace({:ok, our_namespace(type: "ephemeral")})
      mock_object({:error, :not_found})
      mock_deployments({:ok, [%{"spec" => %{"environment" => "production"}}]})

      assert events(run(:delete, environment(3, type: "ephemeral"))) == []
    end

    # D-174: a cluster restore can bring the namespace back before its object.
    @tag evidence: "D-174"
    test "leaves a production environment's namespace, and says so" do
      mock_namespace({:ok, our_namespace()})
      mock_object({:error, :not_found})

      {result, log} = ExUnit.CaptureLog.with_log(fn -> run(:delete, environment(3)) end)

      assert events(result) == []
      assert log =~ "ehos-env-production has no object of its own environment"
    end

    test "leaves the namespace when it cannot be read" do
      mock_namespace({:error, :timeout})

      assert events(run(:delete, environment(3, type: "ephemeral"))) == []
    end
  end

  # The account is in place, recorded at its storage, and the server holds it as it is, and
  # `streams` in it.
  defp mock_with_account(keys, streams, opts \\ []) do
    mock_resources(self())
    mock_account_keys(keys)
    mock_keys(keys)
    mock_ca()

    limits = Settings.limits(Ehos.NatsSettings.settings(), "production")

    held =
      Jwt.account(keys.signing, Nkey.public_key(Keys.account(keys, @uid)),
        name: "production",
        issued_at: ~U[2026-11-28 12:00:00Z],
        jetstream: limits
      )

    FakeJetStream.stub(streams, Keyword.put(opts, :account_jwt, held))
  end

  # billing publishes invoices, and office's ledger takes them.
  defp mock_ledger do
    mock_deployments(
      {:ok,
       [
         deployment("billing", %{"publishes" => [%{"name" => @invoices, "fields" => ["id"]}]}),
         deployment("office", %{
           "subscribes" => [%{"name" => @invoices, "consumers" => [@ledger]}]
         })
       ]}
    )
  end

  defp mock_ca do
    %{cert: der} = :public_key.pkix_test_root_cert(~c"EHOS test CA", [])
    pem = :public_key.pem_encode([{:Certificate, der, :not_encrypted}])

    expect(KubeMock, :get, fn _conn, "v1", "ConfigMap", "ehos-system", "ehos-nats-ca" ->
      {:ok, %{"data" => %{"ca.crt" => pem}}}
    end)
  end

  defp deployment(application, spec),
    do: %{
      "metadata" => %{
        "name" => "#{application}-production",
        "uid" => "#{application}-uid",
        "generation" => 1
      },
      "spec" => Map.merge(%{"application" => application, "environment" => "production"}, spec)
    }

  # The finalizer is added to the environment as it was read.
  defp mock_finalizer_added do
    expect(KubeMock, :put_finalizers, fn _conn,
                                         %{"metadata" => %{"resourceVersion" => "7"}},
                                         [@finalizer] ->
      :ok
    end)
  end

  defp mock_room(answer) do
    expect(KubeMock, :list_namespace, fn _conn, _api, "EhosEnvironment", "ehos-system" ->
      answer
    end)
  end

  defp mock_account_lookup(keys, answer) do
    lookup = "$SYS.REQ.ACCOUNT.#{Nkey.public_key(Keys.account(keys, @uid))}.CLAIMS.LOOKUP"
    expect(ConnectorMock, :request, fn _connection, ^lookup, "", 5_000 -> answer end)
  end

  # The keys, then the environment, read again under the accounts' lock; as nothing else has
  # revoked a user since, the pass's own copy of it stands.
  defp mock_account_keys(keys) do
    mock_keys(keys)
    mock_object({:error, :not_found})
  end

  defp mock_keys(keys) do
    expect(KubeMock, :get, fn _conn, "v1", "Secret", "ehos-system", "ehos-nats-keys" ->
      {:ok, Keys.secret(keys, "ehos-system")}
    end)
  end

  defp mock_put_finalizers(finalizers, answer),
    do: expect(KubeMock, :put_finalizers, fn _conn, _object, ^finalizers -> answer end)

  # Every write succeeds; `made` receives each manifest in the order it was written.
  defp mock_realised(made) do
    KubeMock
    |> expect(:create, 2, fn _conn, manifest ->
      send(made, {:made, manifest["kind"], manifest["metadata"]["name"]})
      :ok
    end)
    |> expect(:apply, 6, fn _conn, manifest ->
      send(made, {:made, manifest["kind"], manifest["metadata"]["name"]})
      :ok
    end)

    mock_retired()
    mock_no_pull_credential()
  end

  # Every write succeeds; `test` receives the LimitRange's and the ResourceQuota's specs.
  defp mock_resources(test) do
    mock_create(2, :ok)

    expect(KubeMock, :apply, 6, fn _conn, manifest ->
      if manifest["kind"] in ["ResourceQuota", "LimitRange"],
        do: send(test, {manifest["kind"], manifest["spec"]})

      :ok
    end)

    mock_retired()
    mock_no_pull_credential()
  end

  defp mock_create(times \\ 1, answer),
    do: expect(KubeMock, :create, times, fn _conn, _manifest -> answer end)

  defp mock_apply(times \\ 1, answer),
    do: expect(KubeMock, :apply, times, fn _conn, _manifest -> answer end)

  # The first write, the LimitRange's, is refused until the operator's new binding takes effect;
  # `test` receives each write that is not.
  defp mock_apply_forbidden_until_bound(test) do
    attempts = :counters.new(1, [])

    stub(KubeMock, :apply, fn _conn, manifest ->
      :counters.add(attempts, 1, 1)

      if manifest["kind"] == "LimitRange" and :counters.get(attempts, 1) == 1 do
        {:error,
         {:forbidden,
          ~s(limitranges "ehos-environment" is forbidden: User "system:serviceaccount:) <>
            ~s(ehos-system:ehos-operator" cannot patch resource "limitranges")}}
      else
        send(test, {:made, manifest["kind"], manifest["metadata"]["name"]})
        :ok
      end
    end)
  end

  # D-175: the rule an earlier release wrote to admit every pod to a utility service's is gone.
  defp mock_retired(answer \\ {:error, :not_found}) do
    expect(KubeMock, :delete, fn _conn,
                                 "networking.k8s.io/v1",
                                 "NetworkPolicy",
                                 "ehos-env-production",
                                 "ehos-admit-same-namespace-to-services" ->
      answer
    end)
  end

  # The installation has no pull credential (the tests' settings), and the namespace holds no copy.
  defp mock_no_pull_credential, do: mock_pull_credential({:error, :not_found})

  defp mock_pull_credential(answer) do
    expect(KubeMock, :get, fn _conn, "v1", "Secret", "ehos-env-production", "ehos-pull" ->
      answer
    end)
  end

  defp mock_namespace(times \\ 1, answer) do
    expect(KubeMock, :get, times, fn _conn, "v1", "Namespace", nil, "ehos-env-production" ->
      answer
    end)
  end

  defp mock_object(answer) do
    expect(KubeMock, :get, fn _conn, _api, "EhosEnvironment", "ehos-system", "production" ->
      answer
    end)
  end

  defp mock_deployments(answer) do
    expect(KubeMock, :list, fn _conn,
                               _api,
                               "EhosDeployment",
                               "ehos-system",
                               %{"ehos.empowered.house/environment" => "production"} ->
      answer
    end)
  end

  defp mock_addresses(kind, labels, answer) do
    expect(KubeMock, :list, fn _conn, _api, ^kind, "ehos-addresses", ^labels -> answer end)
  end

  # Neither the routes nor the services in ehos-addresses hold anything of the environment's.
  defp mock_no_addresses(labels) do
    expect(KubeMock, :list, 2, fn _conn, _api, kind, "ehos-addresses", ^labels
                                  when kind in ["Ingress", "Service"] ->
      {:ok, []}
    end)
  end

  defp mock_delete(kind, namespace, name, answer) do
    expect(KubeMock, :delete, fn _conn, _api, ^kind, ^namespace, ^name -> answer end)
  end

  # Each of `times` deletions succeeds, and `test` receives what it deleted.
  defp mock_deletes(times, test) do
    expect(KubeMock, :delete, times, fn _conn, _api, kind, namespace, name ->
      send(test, {:deleted, kind, namespace, name})
      :ok
    end)
  end

  # The namespace is deleted only while its uid is the one read: `test` receives what was deleted.
  defp mock_namespace_deleted(test, answer \\ :ok) do
    expect(KubeMock, :delete_exact, fn _conn, "v1", "Namespace", nil, name, @namespace_uid ->
      send(test, {:deleted, "Namespace", nil, name})
      answer
    end)
  end
end
