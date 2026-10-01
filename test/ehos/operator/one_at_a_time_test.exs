defmodule Ehos.Operator.OneAtATimeTest do
  # D-65: two passes over one EHOS object never overlap, and each starts from the object as it is
  # now, so a pass from an older copy cannot drop what the one before it recorded.
  use ExUnit.Case, async: true
  use Bonny.Axn.Test

  import Mox

  alias Ehos.Operator.{KubeMock, OneAtATime}

  @moduletag evidence: "D-65"

  setup :verify_on_exit!

  defp object(name, status \\ %{}) do
    %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{"name" => name, "namespace" => "ehos-system"},
      "status" => status
    }
  end

  defp step(axn), do: OneAtATime.call(axn, OneAtATime.init([]))

  # Whether another process could take the lock now, without waiting.
  defp free?(resource) do
    task =
      Task.async(fn ->
        lock = {OneAtATime.lock_id(resource), self()}
        free? = :global.set_lock(lock, [node()], 0)
        if free?, do: :global.del_lock(lock, [node()])
        free?
      end)

    Task.await(task)
  end

  test "a pass works from the object as it is now, and holds it until its status is written" do
    name = "ledger-#{System.unique_integer([:positive])}"
    current = object(name, %{"stalled" => 2})

    stub(KubeMock, :get, fn _conn, _api, "EhosDeployment", "ehos-system", ^name ->
      {:ok, current}
    end)

    axn = step(axn(:reconcile, resource: object(name), conn: %K8s.Conn{}))

    assert axn.resource == current
    refute free?(current)

    Bonny.Axn.run_after_processed(axn)
    assert free?(current)
  end

  test "a second pass waits for the first" do
    name = "ledger-#{System.unique_integer([:positive])}"
    stub(KubeMock, :get, fn _conn, _api, _kind, _namespace, ^name -> {:ok, object(name)} end)
    first = step(axn(:modify, resource: object(name), conn: %K8s.Conn{}))
    parent = self()

    second =
      Task.async(fn ->
        Mox.allow(KubeMock, parent, self())
        step(axn(:reconcile, resource: object(name), conn: %K8s.Conn{}))
        send(parent, :second_started)
      end)

    refute_receive :second_started, 200
    Bonny.Axn.run_after_processed(first)
    assert_receive :second_started, 1_000
    Task.await(second)
  end

  test "an object gone, or that cannot be read, gets no pass now" do
    for answer <- [{:error, :not_found}, {:error, :timeout}] do
      name = "ledger-#{System.unique_integer([:positive])}"
      stub(KubeMock, :get, fn _conn, _api, _kind, _namespace, ^name -> answer end)

      axn = step(axn(:reconcile, resource: object(name), conn: %K8s.Conn{}))
      assert axn.halted
      Bonny.Axn.run_after_processed(axn)
      assert free?(object(name))
    end
  end

  test "a deletion is not read again, and what is not EHOS's is not locked" do
    name = "ledger-#{System.unique_integer([:positive])}"
    # Mox fails the test on any call it was not told to expect.
    deleted = step(axn(:delete, resource: object(name), conn: %K8s.Conn{}))
    refute deleted.halted
    Bonny.Axn.run_after_processed(deleted)

    service = %{
      "apiVersion" => "v1",
      "kind" => "Service",
      "metadata" => %{"name" => name, "namespace" => "ehos-env-production"}
    }

    passed = step(axn(:modify, resource: service, conn: %K8s.Conn{}))
    assert passed.resource == service
    assert free?(service)
  end
end
