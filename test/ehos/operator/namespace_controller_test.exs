defmodule Ehos.Operator.NamespaceControllerTest do
  # D-172: a namespace the operator made for an environment is deleted once its EhosEnvironment is
  # gone, whatever left it, and only once no deployment names the environment.
  use ExUnit.Case, async: true
  use Bonny.Axn.Test

  import Hammox

  alias Ehos.Operator.{Environment, KubeMock, NamespaceController}
  alias Ehos.Operator.Nats.{ConnectorMock, Keys, Nkey}

  @moduletag evidence: "D-172"
  # What is left alone is logged, which the tests expect.
  @moduletag :capture_log

  @uid "e7a0c2d4-0000-4000-8000-000000000000"
  @namespace_uid "6c1f0e3a-0000-4000-8000-000000000000"

  @addresses %{
    "app.kubernetes.io/managed-by" => "ehos-operator",
    "ehos.empowered.house/environment" => "production",
    "ehos.empowered.house/namespace-uid" => @namespace_uid
  }

  setup :verify_on_exit!
  setup {Ehos.SettingsStubs, :real}

  # D-174: the sweep deletes only an ephemeral environment's namespace on its own.
  defp namespace(uid \\ @uid, type \\ "ephemeral"),
    do:
      put_in(Environment.namespace("production", uid, type), ["metadata", "uid"], @namespace_uid)

  # A namespace made before D-172 and D-174 has neither the uid label nor the type label.
  defp made_before_the_labels(namespace),
    do:
      update_in(
        namespace,
        ["metadata", "labels"],
        &Map.drop(&1, [
          "ehos.empowered.house/environment-uid",
          "ehos.empowered.house/environment-type"
        ])
      )

  defp object(uid), do: %{"metadata" => %{"name" => "production", "uid" => uid}}

  defp run(action, namespace) do
    action
    |> axn(resource: namespace, conn: %K8s.Conn{})
    |> NamespaceController.call(NamespaceController.init([]))
  end

  describe "a namespace whose environment is gone" do
    test "is deleted, its addresses first" do
      mock_object({:error, :not_found})
      mock_deployments({:ok, []})

      mock_addresses(
        "Ingress",
        {:ok, [%{"metadata" => %{"name" => "ehos-address-left"}}]}
      )

      mock_addresses("Service", {:ok, []})
      mock_deletes(1, self())
      mock_namespace_deleted(self())

      run(:reconcile, namespace())

      assert_received {:deleted, "Ingress", "ehos-addresses", "ehos-address-left"}
      assert_received {:deleted, "Namespace", nil, "ehos-env-production"}
    end

    # D-206 (#1949): its account goes first, while its label still names its object's uid, and the
    # namespace waits for it.
    @tag evidence: "D-206"
    test "has its account for events removed first, and waits for it" do
      keys = Keys.new()
      stub(Ehos.Operator.SettingsMock, :nats, fn -> Ehos.NatsSettings.settings() end)
      lookup = "$SYS.REQ.ACCOUNT.#{Nkey.public_key(Keys.account(keys, @uid))}.CLAIMS.LOOKUP"

      for answer <- [{:error, :timeout}, {:ok, ""}] do
        mock_object({:error, :not_found})
        mock_deployments({:ok, []})

        expect(KubeMock, :get, fn _conn, "v1", "Secret", "ehos-system", "ehos-nats-keys" ->
          {:ok, Keys.secret(keys, "ehos-system")}
        end)

        expect(ConnectorMock, :request, fn _connection, ^lookup, "", 5_000 -> answer end)
      end

      run(:reconcile, namespace())

      mock_addresses("Ingress", {:ok, []})
      mock_addresses("Service", {:ok, []})
      mock_namespace_deleted(self())
      run(:reconcile, namespace())

      assert_received {:deleted, "Namespace", nil, "ehos-env-production"}
    end

    test "is deleted as soon as it is added, when it was made after its object went" do
      mock_object({:error, :not_found})
      mock_deployments({:ok, []})
      mock_addresses("Ingress", {:ok, []})
      mock_addresses("Service", {:ok, []})
      mock_namespace_deleted(self())

      run(:add, namespace())

      assert_received {:deleted, "Namespace", nil, "ehos-env-production"}
    end

    test "is deleted when an object of its name with another uid is there now" do
      mock_object({:ok, object("a-later-uid")})
      mock_deployments({:ok, []})
      mock_addresses("Ingress", {:ok, []})
      mock_addresses("Service", {:ok, []})
      mock_namespace_deleted(self())

      run(:reconcile, namespace())

      assert_received {:deleted, "Namespace", nil, "ehos-env-production"}
    end

    @tag evidence: "D-174"
    test "is left, and logged, when it is a production environment's" do
      mock_object({:error, :not_found})

      log =
        ExUnit.CaptureLog.capture_log(fn -> run(:reconcile, namespace(@uid, "production")) end)

      assert log =~
               "The namespace ehos-env-production has no object of its own environment"

      assert log =~ "its type is production"

      mock_object({:ok, object("a-later-uid")})

      log =
        ExUnit.CaptureLog.capture_log(fn -> run(:reconcile, namespace(@uid, "production")) end)

      assert log =~ "ehos-env-production has no object of its own environment"
    end

    @tag evidence: "D-174"
    test "made before the labels, is left, and logged, since its type is not known" do
      mock_object({:error, :not_found})

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          run(:reconcile, made_before_the_labels(namespace()))
        end)

      assert log =~ "ehos-env-production has no object of its own environment"
      assert log =~ "its type is not known"
    end

    test "is left when the namespace of its name is another one by the time it is deleted" do
      mock_object({:error, :not_found})
      mock_deployments({:ok, []})
      mock_addresses("Ingress", {:ok, []})
      mock_addresses("Service", {:ok, []})
      mock_namespace_deleted(self(), {:error, :conflict})

      run(:reconcile, namespace())

      assert_received {:deleted, "Namespace", nil, "ehos-env-production"}
    end

    test "waits only for the deployments made before a later object of its name" do
      mock_object(
        {:ok,
         %{
           "metadata" => %{
             "name" => "production",
             "uid" => "a-later-uid",
             "creationTimestamp" => "2026-11-12T10:00:00Z"
           }
         }}
      )

      mock_deployments(
        {:ok,
         [
           %{
             "metadata" => %{"creationTimestamp" => "2026-11-12T10:00:05Z"},
             "spec" => %{"environment" => "production"}
           }
         ]}
      )

      mock_addresses("Ingress", {:ok, []})
      mock_addresses("Service", {:ok, []})
      mock_namespace_deleted(self())

      run(:reconcile, namespace())

      assert_received {:deleted, "Namespace", nil, "ehos-env-production"}

      mock_object(
        {:ok,
         %{
           "metadata" => %{
             "name" => "production",
             "uid" => "a-later-uid",
             "creationTimestamp" => "2026-11-12T10:00:00Z"
           }
         }}
      )

      mock_deployments(
        {:ok,
         [
           %{
             "metadata" => %{"creationTimestamp" => "2026-11-12T09:59:00Z"},
             "spec" => %{"environment" => "production"}
           }
         ]}
      )

      run(:reconcile, namespace())

      refute_received {:deleted, "Namespace", nil, _namespace}
    end

    test "does not wait for a deployment made in the same second as a later object of its name" do
      mock_object(
        {:ok,
         %{
           "metadata" => %{
             "name" => "production",
             "uid" => "a-later-uid",
             "creationTimestamp" => "2026-11-12T10:00:00Z"
           }
         }}
      )

      mock_deployments(
        {:ok,
         [
           %{
             "metadata" => %{"creationTimestamp" => "2026-11-12T10:00:00Z"},
             "spec" => %{"environment" => "production"}
           }
         ]}
      )

      mock_addresses("Ingress", {:ok, []})
      mock_addresses("Service", {:ok, []})
      mock_namespace_deleted(self())

      run(:reconcile, namespace())

      assert_received {:deleted, "Namespace", nil, "ehos-env-production"}
    end

    @tag evidence: "D-100"
    test "is kept while a deployment still names the environment" do
      mock_object({:error, :not_found})
      mock_deployments({:ok, [%{"spec" => %{"environment" => "production"}}]})

      run(:reconcile, namespace())
    end

    test "is kept when its deployments cannot be listed" do
      mock_object({:error, :not_found})
      mock_deployments({:error, :timeout})

      run(:reconcile, namespace())
    end

    test "is kept while an address cannot be removed" do
      mock_object({:error, :not_found})
      mock_deployments({:ok, []})
      mock_addresses("Ingress", {:error, :timeout})

      run(:reconcile, namespace())
    end
  end

  describe "a namespace that is kept" do
    test "its object's, of that uid" do
      mock_object({:ok, object(@uid)})

      run(:reconcile, namespace())
    end

    test "made before the uid label, while an object of its name is there" do
      mock_object({:ok, object("any-uid")})

      run(:reconcile, made_before_the_labels(namespace()))
    end

    test "one whose object cannot be read" do
      mock_object({:error, :timeout})

      run(:reconcile, namespace())
    end

    test "one being deleted already" do
      run(:reconcile, put_in(namespace(), ["metadata", "deletionTimestamp"], "now"))
    end

    test "one the operator did not make, or not under the environment's name" do
      run(
        :reconcile,
        put_in(namespace(), ["metadata", "labels", "app.kubernetes.io/managed-by"], "Helm")
      )

      run(:reconcile, put_in(namespace(), ["metadata", "name"], "ehos-env-staging"))
      run(:reconcile, %{"metadata" => %{"name" => "default", "labels" => %{}}})
    end

    test "on a change or its deletion, which say nothing of its object" do
      run(:modify, namespace())
      run(:delete, namespace())
    end
  end

  # Each test above expects only the calls it mocks: any other fails it.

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

  defp mock_addresses(kind, answer) do
    expect(KubeMock, :list, fn _conn, _api, ^kind, "ehos-addresses", @addresses -> answer end)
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
