defmodule Ehos.Operator.EnvironmentControllerTest do
  # D-55: the operator realises an environment as its namespace, binding, quota, limits and network
  # rules, holds it with a finalizer, and removes the namespace before letting the object go.
  use ExUnit.Case, async: true
  use Bonny.Axn.Test

  import Hammox

  alias Ehos.Operator.{Environment, EnvironmentController, KubeMock}

  @moduletag evidence: "D-55"
  # A refused write is logged as a warning, which the tests expect.
  @moduletag :capture_log

  @finalizer "ehos.empowered.house/environment"
  @namespace_uid "6c1f0e3a-0000-4000-8000-000000000000"

  setup :verify_on_exit!
  setup {Ehos.SettingsStubs, :real}

  defp environment(generation, opts \\ []) do
    metadata =
      %{
        "name" => "production",
        "namespace" => "ehos-system",
        "generation" => generation,
        "resourceVersion" => "7"
      }
      |> maybe_put("finalizers", opts[:finalizers])
      |> maybe_put("deletionTimestamp", opts[:deleting] && "2026-09-29T10:00:00Z")

    %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosEnvironment",
      "metadata" => metadata,
      "spec" => %{"type" => "production"},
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
    namespace = put_in(Environment.namespace("production"), ["metadata", "uid"], @namespace_uid)

    if opts[:deleting],
      do: put_in(namespace, ["metadata", "deletionTimestamp"], "2026-09-29T10:00:00Z"),
      else: namespace
  end

  # Every write succeeds; `made` receives each manifest in the order it was written.
  defp expect_realised(made) do
    KubeMock
    |> expect(:create, 2, fn _conn, manifest ->
      send(made, {:made, manifest["kind"], manifest["metadata"]["name"]})
      :ok
    end)
    |> expect(:apply, 6, fn _conn, manifest ->
      send(made, {:made, manifest["kind"], manifest["metadata"]["name"]})
      :ok
    end)
    |> expect_no_pull_credential()
  end

  # The installation has no pull credential (the tests' settings), and the namespace holds no copy.
  defp expect_no_pull_credential(mock) do
    expect(mock, :get, fn _conn, "v1", "Secret", "ehos-env-production", "ehos-pull" ->
      {:error, :not_found}
    end)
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
      test = self()

      expect(KubeMock, :put_finalizers, fn _conn, object, finalizers ->
        assert object["metadata"]["resourceVersion"] == "7"
        assert finalizers == [@finalizer]
        :ok
      end)

      expect_realised(test)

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

    # Every write succeeds; `test` receives the LimitRange's and the ResourceQuota's specs.
    defp expect_resources(test) do
      KubeMock
      |> expect(:create, 2, fn _conn, _manifest -> :ok end)
      |> expect(:apply, 6, fn _conn, manifest ->
        if manifest["kind"] in ["ResourceQuota", "LimitRange"],
          do: send(test, {manifest["kind"], manifest["spec"]})

        :ok
      end)
      |> expect_no_pull_credential()
    end

    test "its own, within the chart's ceiling, are applied" do
      expect_resources(self())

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
      expect_resources(self())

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
      expect_resources(self())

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
      expect_resources(self())

      assert %{"status" => "True"} = ready(run(:add, ephemeral(%{"type" => "ephemeral"})))
      assert_received {"ResourceQuota", %{"hard" => %{"pods" => "6", "requests.cpu" => "500m"}}}
    end

    # D-143 amends D-98: a spec above a ceiling lowered under it is applied at the ceiling's values.
    @tag evidence: "D-143"
    test "above the ceiling are applied at the ceiling's values, and reported clamped" do
      expect_resources(self())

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
      KubeMock
      |> expect(:create, 2, fn _conn, _manifest -> :ok end)
      |> expect(:apply, 6, fn _conn, _manifest -> :ok end)
      |> expect(:get, fn _conn, "v1", "Secret", "ehos-env-production", "ehos-pull" ->
        {:error, :timeout}
      end)

      result = run(:add, ephemeral(%{"type" => "ephemeral", "quota" => %{"pods" => "30"}}))

      assert %{"status" => "False", "reason" => "PullCredentialNotApplied"} = ready(result)
      assert %{"status" => "True", "reason" => "AboveCeiling"} = clamped(result)
    end

    test "within the ceiling are reported as applied" do
      expect_resources(self())

      result = run(:add, ephemeral(%{"type" => "ephemeral", "quota" => %{"pods" => "5"}}))

      assert %{"status" => "False", "reason" => "WithinCeiling"} = clamped(result)
    end

    # #1013's review: a CPU limit an older template gave is left out, which is no clamp, and its
    # CPU request kept.
    test "a CPU limit is left out and said so, and reported as no clamp" do
      expect_resources(self())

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
      expect_resources(self())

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
      expect_resources(self())

      assert %{"status" => "True"} = ready(run(:add, production(%{"type" => "production"})))
      assert_received {"ResourceQuota", %{"hard" => %{"pods" => "20", "requests.cpu" => "2"}}}
    end

    test "above the ceiling is applied at the ceiling's values, and reported clamped" do
      expect_resources(self())

      spec = %{"type" => "production", "quota" => %{"requests.memory" => "16Gi"}}
      result = run(:add, production(spec))

      assert %{"status" => "True"} = ready(result)
      assert_received {"ResourceQuota", %{"hard" => %{"requests.memory" => "4Gi"}}}

      assert %{"status" => "True", "message" => message} = clamped(result)
      assert message =~ "requests.memory 16Gi is held to the ceiling's 4Gi"
    end
  end

  test "periodic reconciliation finds everything in place, and publishes no event" do
    KubeMock
    |> expect(:create, 2, fn _conn, _manifest -> {:error, :already_exists} end)
    |> expect(:get, fn _conn, "v1", "Namespace", nil, "ehos-env-production" ->
      {:ok, our_namespace()}
    end)
    |> expect(:apply, 6, fn _conn, _manifest -> :ok end)
    |> expect_no_pull_credential()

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
      KubeMock
      |> expect(:create, 2, fn _conn, _manifest -> :ok end)
      |> expect(:apply, 6, fn _conn, _manifest -> :ok end)
      |> expect(:get, fn _conn, "v1", "Secret", "ehos-env-production", "ehos-pull" ->
        {:ok, Environment.pull_secret("production", "{}")}
      end)
      |> expect(:delete, fn _conn, "v1", "Secret", "ehos-env-production", "ehos-pull" -> :ok end)

      assert %{"status" => "True"} = ready(run(:add, environment(1, finalizers: [@finalizer])))
    end

    test "a Secret of that name the operator did not make is left alone" do
      KubeMock
      |> expect(:create, 2, fn _conn, _manifest -> :ok end)
      |> expect(:apply, 6, fn _conn, _manifest -> :ok end)
      |> expect(:get, fn _conn, "v1", "Secret", "ehos-env-production", "ehos-pull" ->
        {:ok, %{"kind" => "Secret", "metadata" => %{"name" => "ehos-pull"}}}
      end)

      assert %{"status" => "True"} = ready(run(:add, environment(1, finalizers: [@finalizer])))
    end
  end

  test "a namespace of that name that is not this environment's is left alone" do
    KubeMock
    |> expect(:create, fn _conn, _namespace -> {:error, :already_exists} end)
    |> expect(:get, fn _conn, "v1", "Namespace", nil, "ehos-env-production" ->
      {:ok, %{"metadata" => %{"name" => "ehos-env-production", "labels" => %{}}}}
    end)

    result = run(:add, environment(1, finalizers: [@finalizer]))

    assert %{"status" => "False", "reason" => "NamespaceTaken"} = ready(result)
    assert [%{reason: "NamespaceTaken", event_type: :Warning}] = events(result)
  end

  test "a namespace still being deleted is waited for" do
    KubeMock
    |> expect(:create, fn _conn, _namespace -> {:error, :already_exists} end)
    |> expect(:get, fn _conn, _api, _kind, _ns, _name -> {:ok, our_namespace(deleting: true)} end)

    result = run(:add, environment(1, finalizers: [@finalizer]))

    assert %{"status" => "False", "reason" => "NamespaceTerminating"} = ready(result)
  end

  test "a write refused until the new binding takes effect is asked again" do
    test = self()
    attempts = :counters.new(1, [])

    KubeMock
    |> expect(:create, 2, fn _conn, _manifest -> :ok end)
    |> stub(:apply, fn _conn, manifest ->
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
    |> expect_no_pull_credential()

    result = run(:add, environment(1, finalizers: [@finalizer]))

    assert %{"status" => "True"} = ready(result)
    assert {"LimitRange", "ehos-environment"} in made()
  end

  test "an admission policy's refusal is final, and is not asked again" do
    KubeMock
    |> expect(:create, 2, fn _conn, _manifest -> :ok end)
    |> expect(:apply, fn _conn, _quota ->
      {:error, {:forbidden, "ValidatingAdmissionPolicy 'x' with binding 'x' denied request: no"}}
    end)

    result = run(:add, environment(1, finalizers: [@finalizer]))

    assert %{"reason" => "NotApplied", "message" => message} = ready(result)
    assert message =~ "denied request"
  end

  test "a write the API server refuses leaves the environment not ready, saying which" do
    KubeMock
    |> expect(:create, 2, fn _conn, _manifest -> :ok end)
    |> expect(:apply, fn _conn, _limits -> {:error, {:invalid, "spec.limits: Invalid value"}} end)

    result = run(:modify, environment(2, finalizers: [@finalizer]))

    assert %{"status" => "False", "reason" => "NotApplied", "message" => message} = ready(result)
    assert message == "LimitRange ehos-environment: spec.limits: Invalid value"
  end

  test "a namespace the API server does not create is reported, and nothing else is tried" do
    expect(KubeMock, :create, fn _conn, _namespace -> {:error, :timeout} end)

    result = run(:add, environment(1, finalizers: [@finalizer]))

    assert %{"reason" => "NamespaceNotCreated", "message" => message} = ready(result)
    assert message =~ "did not answer in time"
  end

  test "a namespace that exists but cannot be read is reported" do
    KubeMock
    |> expect(:create, fn _conn, _namespace -> {:error, :already_exists} end)
    |> expect(:get, fn _conn, _api, _kind, _ns, _name -> {:error, :timeout} end)

    assert %{"reason" => "NamespaceUnreadable"} =
             ready(run(:add, environment(1, finalizers: [@finalizer])))
  end

  test "a RoleBinding the API server refuses is reported, and nothing more is written" do
    KubeMock
    |> expect(:create, fn _conn, _namespace -> :ok end)
    |> expect(:create, fn _conn, _binding -> {:error, {:forbidden, "denied request"}} end)

    assert %{"reason" => "RoleBindingNotCreated", "message" => "denied request"} =
             ready(run(:add, environment(1, finalizers: [@finalizer])))
  end

  test "a finalizer that cannot be added stops the environment before anything is made" do
    expect(KubeMock, :put_finalizers, fn _conn, _object, _finalizers -> {:error, :conflict} end)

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

  describe "a deleted environment" do
    test "has its namespace deleted, and keeps its finalizer until the namespace is gone" do
      test = self()

      # D-117, #828: what its deployments left in ehos-addresses, found by its namespace's uid, so
      # none of an environment made again under its name.
      addresses = %{
        "app.kubernetes.io/managed-by" => "ehos-operator",
        "ehos.empowered.house/environment" => "production",
        "ehos.empowered.house/namespace-uid" => @namespace_uid
      }

      KubeMock
      |> expect(:get, fn _conn, "v1", "Namespace", nil, "ehos-env-production" ->
        {:ok, our_namespace()}
      end)
      |> expect(:list, fn _conn,
                          _api,
                          "EhosDeployment",
                          "ehos-system",
                          %{"ehos.empowered.house/environment" => "production"} ->
        # Another environment's deployment does not hold this one's namespace.
        {:ok, [%{"spec" => %{"environment" => "staging"}}]}
      end)
      |> expect(:list, fn _conn, _api, "Ingress", "ehos-addresses", ^addresses ->
        {:ok, [%{"metadata" => %{"name" => "ehos-address-left"}}]}
      end)
      |> expect(:list, fn _conn, _api, "Service", "ehos-addresses", ^addresses ->
        {:ok, [%{"metadata" => %{"name" => "ehos-address-left"}}]}
      end)
      |> expect(:delete, 3, fn _conn, _api, kind, namespace, name ->
        send(test, {:deleted, kind, namespace, name})
        :ok
      end)

      result = run(:modify, environment(2, finalizers: [@finalizer], deleting: true))

      assert result.halted
      assert events(result) == []

      assert_received {:deleted, "Ingress", "ehos-addresses", "ehos-address-left"}
      assert_received {:deleted, "Service", "ehos-addresses", "ehos-address-left"}
      assert_received {:deleted, "Namespace", nil, "ehos-env-production"}
    end

    test "keeps its namespace while its addresses cannot be listed or removed" do
      KubeMock
      |> expect(:get, 2, fn _conn, "v1", "Namespace", nil, "ehos-env-production" ->
        {:ok, our_namespace()}
      end)
      |> expect(:list, fn _conn, _api, "EhosDeployment", _ns, _labels -> {:ok, []} end)
      |> expect(:list, fn _conn, _api, "Ingress", "ehos-addresses", _labels ->
        {:error, :timeout}
      end)
      |> expect(:list, fn _conn, _api, "EhosDeployment", _ns, _labels -> {:ok, []} end)
      |> expect(:list, fn _conn, _api, "Ingress", "ehos-addresses", _labels ->
        {:ok, [%{"metadata" => %{"name" => "ehos-address-left"}}]}
      end)
      |> expect(:delete, fn _conn, _api, "Ingress", "ehos-addresses", _name ->
        {:error, {:forbidden, "no"}}
      end)

      deleted = environment(2, finalizers: [@finalizer], deleting: true)

      for _attempt <- 1..2, do: assert(run(:reconcile, deleted).halted)
    end

    @tag evidence: "D-100"
    test "keeps its namespace while a deployment there is still being removed" do
      KubeMock
      |> expect(:get, fn _conn, "v1", "Namespace", nil, "ehos-env-production" ->
        {:ok, our_namespace()}
      end)
      |> expect(:list, fn _conn,
                          _api,
                          "EhosDeployment",
                          "ehos-system",
                          %{"ehos.empowered.house/environment" => "production"} ->
        {:ok, [%{"spec" => %{"environment" => "production"}}]}
      end)

      result = run(:reconcile, environment(2, finalizers: [@finalizer], deleting: true))

      assert result.halted
      assert events(result) == []
    end

    test "keeps its namespace when its deployments cannot be listed" do
      KubeMock
      |> expect(:get, fn _conn, "v1", "Namespace", nil, "ehos-env-production" ->
        {:ok, our_namespace()}
      end)
      |> expect(:list, fn _conn,
                          _api,
                          "EhosDeployment",
                          "ehos-system",
                          %{"ehos.empowered.house/environment" => "production"} ->
        {:error, :timeout}
      end)

      assert run(:reconcile, environment(2, finalizers: [@finalizer], deleting: true)).halted
    end

    test "waits while its namespace is being deleted" do
      expect(KubeMock, :get, fn _conn, _api, _kind, _ns, _name ->
        {:ok, our_namespace(deleting: true)}
      end)

      result = run(:reconcile, environment(2, finalizers: [@finalizer], deleting: true))

      assert result.halted
      assert events(result) == []
    end

    test "is let go once its namespace is gone, keeping anyone else's finalizers" do
      # D-117: what was left in ehos-addresses goes first, found by the environment's name alone,
      # since its namespace, whose uid names them, is gone.
      left = %{
        "app.kubernetes.io/managed-by" => "ehos-operator",
        "ehos.empowered.house/environment" => "production"
      }

      KubeMock
      |> expect(:get, fn _conn, _api, _kind, _ns, _name -> {:error, :not_found} end)
      |> expect(:list, fn _conn, _api, "EhosDeployment", _ns, _labels -> {:ok, []} end)
      |> expect(:list, fn _conn, _api, "Ingress", "ehos-addresses", ^left ->
        {:ok, [%{"metadata" => %{"name" => "ehos-address-left"}}]}
      end)
      |> expect(:delete, fn _conn, _api, "Ingress", "ehos-addresses", "ehos-address-left" ->
        :ok
      end)
      |> expect(:list, fn _conn, _api, "Service", "ehos-addresses", ^left -> {:ok, []} end)
      |> expect(:put_finalizers, fn _conn, _object, finalizers ->
        assert finalizers == ["example.com/other"]
        :ok
      end)

      result =
        run(
          :reconcile,
          environment(2, finalizers: ["example.com/other", @finalizer], deleting: true)
        )

      assert result.halted
    end

    test "never deletes a namespace it did not make" do
      KubeMock
      |> expect(:get, fn _conn, _api, _kind, _ns, _name ->
        {:ok, %{"metadata" => %{"name" => "ehos-env-production", "labels" => %{}}}}
      end)
      |> expect(:put_finalizers, fn _conn, _object, [] -> :ok end)

      assert run(:modify, environment(2, finalizers: [@finalizer], deleting: true)).halted
    end

    test "keeps its finalizer when the namespace cannot be read, deleted, or the finalizer removed" do
      KubeMock
      |> expect(:get, fn _conn, _api, _kind, _ns, _name -> {:error, :timeout} end)
      |> expect(:get, fn _conn, _api, _kind, _ns, _name -> {:ok, our_namespace()} end)
      |> expect(:list, fn _conn, _api, "EhosDeployment", _ns, _labels -> {:ok, []} end)
      |> expect(:list, 2, fn _conn, _api, _kind, "ehos-addresses", _labels -> {:ok, []} end)
      |> expect(:delete, fn _conn, _api, _kind, _ns, _name -> {:error, {:forbidden, "no"}} end)
      |> expect(:get, fn _conn, _api, _kind, _ns, _name -> {:error, :not_found} end)
      |> expect(:list, fn _conn, _api, "EhosDeployment", _ns, _labels -> {:ok, []} end)
      |> expect(:list, 2, fn _conn, _api, _kind, "ehos-addresses", _labels -> {:ok, []} end)
      |> expect(:put_finalizers, fn _conn, _object, [] -> {:error, :conflict} end)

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
      result = run(:delete, environment(4))

      assert events(result) == []
      refute Map.has_key?(status(result) || %{}, "conditions")
    end
  end
end
