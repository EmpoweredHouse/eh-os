defmodule Ehos.Operator.OwnedControllerTest do
  # D-55: a change to what the operator made reconciles its owner, found by the object's labels and
  # namespace; the cluster test (test/cluster/rollout_test.exs) sees an edit undone.
  use ExUnit.Case, async: true
  use Bonny.Axn.Test

  import Hammox

  alias Ehos.Operator.{KubeMock, Manager, OwnedController}

  @moduletag evidence: "D-55"

  setup :verify_on_exit!

  defp object(labels, namespace \\ "ehos-env-production"),
    do: %{"metadata" => %{"name" => "ledger", "namespace" => namespace, "labels" => labels}}

  @labels %{
    "app.kubernetes.io/managed-by" => "ehos-operator",
    "ehos.empowered.house/application" => "ledger",
    "ehos.empowered.house/environment" => "production"
  }

  test "the owner is <application>-<environment>, for an object in that environment's namespace" do
    assert OwnedController.owner(object(@labels)) == {:ok, "ledger-production"}
  end

  test "an address in ehos-addresses belongs to the deployment its labels name (D-117, #828)" do
    assert OwnedController.owner(object(@labels, "ehos-addresses")) == {:ok, "ledger-production"}

    assert OwnedController.owner(
             object(Map.delete(@labels, "ehos.empowered.house/environment"), "ehos-addresses")
           ) == :none
  end

  test "an object the operator did not make, or outside its environment's namespace, has none" do
    assert OwnedController.owner(object(Map.delete(@labels, "ehos.empowered.house/application"))) ==
             :none

    assert OwnedController.owner(object(Map.delete(@labels, "ehos.empowered.house/environment"))) ==
             :none

    assert OwnedController.owner(object(%{@labels | "app.kubernetes.io/managed-by" => "helm"})) ==
             :none

    assert OwnedController.owner(object(@labels, "ehos-env-staging")) == :none
    assert OwnedController.owner(object(@labels, "default")) == :none
    assert OwnedController.owner(%{}) == :none
  end

  test "the periodic list of these objects asks nothing: each owner's own pass covers it" do
    # Hammox fails the test on any call it was not told to expect.
    result =
      :reconcile
      |> axn(resource: object(@labels), conn: %K8s.Conn{})
      |> OwnedController.call(OwnedController.init([]))

    assert result.status == nil
  end

  test "an owner already gone is left alone" do
    mock_owner({:error, :not_found})

    :modify
    |> axn(resource: object(@labels), conn: %K8s.Conn{})
    |> OwnedController.call(OwnedController.init([]))
  end

  # #652: each step of a removal waited for the owner's periodic pass; a change to what it waits
  # for, its Deployment scaled to none or a Job done, now wakes it to take the next.
  test "an owner being deleted is reconciled too, which goes on with its removal" do
    mock_owner(
      {:ok, %{"metadata" => %{"name" => "ledger-production", "deletionTimestamp" => "now"}}}
    )

    :modify
    |> axn(resource: object(@labels), conn: %K8s.Conn{}, operator: Ehos.RecordingOperator)
    |> OwnedController.call(OwnedController.init([]))

    assert_received {:passed, :reconcile, "ledger-production"}
  end

  test "an object of another application's labels is not read for an owner" do
    :modify
    |> axn(resource: object(%{}), conn: %K8s.Conn{})
    |> OwnedController.call(OwnedController.init([]))
  end

  test "the operator watches the five kinds it makes for deployments, by its labels, everywhere" do
    owned = Manager.owned()

    assert Enum.map(owned, &{&1.query.api_version, &1.query.name}) == [
             {"apps/v1", "Deployment"},
             {"v1", "Service"},
             {"networking.k8s.io/v1", "Ingress"},
             {"networking.k8s.io/v1", "NetworkPolicy"},
             {"batch/v1", "Job"}
           ]

    for %{query: query, controller: controller} <- owned do
      assert controller == OwnedController
      assert query.verb == :watch_all_namespaces

      selector = query.query_params[:labelSelector]
      assert selector.match_labels == %{"app.kubernetes.io/managed-by" => {"=", "ehos-operator"}}

      assert [%{"key" => "ehos.empowered.house/application", "operator" => "Exists"}] =
               selector.match_expressions
    end
  end

  # The owner, ledger's production deployment, is read once and answers `answer`.
  defp mock_owner(answer) do
    expect(KubeMock, :get, fn _conn, _api, "EhosDeployment", "ehos-system", "ledger-production" ->
      answer
    end)
  end
end
