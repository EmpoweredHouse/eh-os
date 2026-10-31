defmodule Ehos.Operator.OneAtATimeTest do
  # D-65: passes over one EHOS object never overlap, none waits for another, and each starts from
  # the object as it is now, so a pass from an older copy cannot drop what the one before it
  # recorded.
  use ExUnit.Case, async: false
  use Bonny.Axn.Test

  import Mox

  alias Ehos.Operator.{KubeMock, OneAtATime, Taken}

  @moduletag evidence: "D-65"

  # #1104: Mox may still be global for the test before this one, so the mode is made this
  # test's before it stubs, as Ehos.DataCase does.
  setup :set_mox_private
  setup :verify_on_exit!

  setup do
    start_supervised!(Taken)
    :ok
  end

  defp object(name, status \\ %{}) do
    %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{"name" => name, "namespace" => "ehos-system"},
      "status" => status
    }
  end

  defp pass(action, resource) do
    action
    |> axn(
      resource: resource,
      conn: %K8s.Conn{},
      controller: {Ehos.Operator.DeploymentController, []},
      operator: Ehos.RecordingOperator
    )
    |> OneAtATime.call(OneAtATime.init([]))
  end

  # Whether another process would find the object free now.
  defp free?(resource) do
    task =
      Task.async(fn ->
        case Taken.take(OneAtATime.key(resource)) do
          :taken -> Taken.give_back(OneAtATime.key(resource)) == :done
          :busy -> false
        end
      end)

    Task.await(task)
  end

  test "a pass works from the object as it is now, and holds it until its status is written" do
    current = object("ledger", %{"stalled" => 2})

    stub(KubeMock, :get, fn _conn, _api, "EhosDeployment", "ehos-system", "ledger" ->
      {:ok, current}
    end)

    axn = pass(:reconcile, object("ledger"))
    assert axn.resource == current
    refute axn.halted

    Bonny.Axn.run_after_processed(axn)
    assert free?(current)
    refute_received {:passed, _action, _name}
  end

  test "a pass that finds the object taken stops at once, and the holder passes over it again" do
    stub(KubeMock, :get, fn _conn, _api, _kind, _namespace, "ledger" ->
      {:ok, object("ledger")}
    end)

    first = pass(:modify, object("ledger"))
    parent = self()

    # Two more passes, from other streams, while the first holds it: neither waits.
    for _other <- 1..2 do
      Task.async(fn ->
        Mox.allow(KubeMock, parent, self())
        send(parent, {:other, pass(:reconcile, object("ledger")).halted})
      end)
      |> Task.await()

      assert_received {:other, true}
    end

    # Once the first has written its status, one more pass, from the object as it is then.
    Bonny.Axn.run_after_processed(first)
    assert_received {:passed, :reconcile, "ledger"}
    refute_received {:passed, _action, _name}
  end

  test "a pass that crashes gives its object back" do
    parent = self()

    {pid, ref} =
      spawn_monitor(fn ->
        :taken = Taken.take(OneAtATime.key(object("ledger")))
        send(parent, :took)
        exit(:crashed)
      end)

    assert_receive :took
    assert_receive {:DOWN, ^ref, :process, ^pid, :crashed}
    # The monitor's message reaches the process before the next call.
    assert free?(object("ledger"))
  end

  test "an object gone, or that cannot be read, gets no pass now" do
    for answer <- [{:error, :not_found}, {:error, :timeout}] do
      stub(KubeMock, :get, fn _conn, _api, _kind, _namespace, "ledger" -> answer end)

      axn = pass(:reconcile, object("ledger"))
      assert axn.halted
      Bonny.Axn.run_after_processed(axn)
      assert free?(object("ledger"))
    end
  end

  test "a deletion takes nothing and reads nothing, and what is not EHOS's is not taken" do
    # Mox fails the test on any call it was not told to expect.
    deleted = pass(:delete, object("ledger"))
    refute deleted.halted
    assert free?(object("ledger"))

    service = %{
      "apiVersion" => "v1",
      "kind" => "Service",
      "metadata" => %{"name" => "ledger", "namespace" => "ehos-env-production"}
    }

    assert pass(:modify, service).resource == service
    assert free?(service)
  end

  test "the pass that holds an object may take it again, as a pass inside it would" do
    assert Taken.take(:object) == :taken
    assert Taken.take(:object) == :held_already
    assert Taken.give_back(:object) == :done
    assert Taken.give_back(:object) == :done
  end
end
