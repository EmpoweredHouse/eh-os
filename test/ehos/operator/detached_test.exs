defmodule Ehos.Operator.DetachedTest do
  # D-173: a periodic pass runs in a task of its own, so bonny's 5-second bound on its periodic list
  # never kills it; a watch event, and a pass of a controller that does nothing on a periodic one,
  # run where they are.
  use ExUnit.Case, async: true

  alias Bonny.Axn
  alias Ehos.Operator.{Detached, EnvironmentController, OwnedController}

  @moduletag evidence: "D-173"

  setup context do
    supervisor = start_supervised!({Task.Supervisor, max_children: context[:max_children] || 10})
    %{opts: Detached.init(supervisor: supervisor, wait: 100)}
  end

  defp pass(action, controller \\ EnvironmentController, assigns \\ %{}) do
    [
      action: action,
      conn: %K8s.Conn{},
      resource: %{"kind" => "EhosEnvironment", "metadata" => %{"name" => "production"}},
      controller: {controller, []},
      operator: Ehos.PassingOperator
    ]
    |> Axn.new!()
    |> then(&%{&1 | assigns: Map.merge(%{test: self()}, assigns)})
  end

  test "a periodic pass runs in a task of its own, and is given back halted", %{opts: opts} do
    result = Detached.call(pass(:reconcile), opts)

    assert result.halted
    assert_received {:passed, task}
    assert task != self()
    assert_received {:after, ^task}
  end

  test "a periodic pass slower than the wait goes on after the step has given it back", %{
    opts: opts
  } do
    {elapsed, result} =
      :timer.tc(fn ->
        Detached.call(pass(:reconcile, EnvironmentController, %{sleep: 300}), opts)
      end)

    assert result.halted
    assert elapsed < 300_000
    assert_received {:passed, task}
    refute_received {:after, _task}
    assert_receive {:after, ^task}, 1_000
  end

  @tag max_children: 0
  test "a periodic pass is dropped until the next round when too many run at once", %{
    opts: opts
  } do
    {result, log} = ExUnit.CaptureLog.with_log(fn -> Detached.call(pass(:reconcile), opts) end)

    assert result.halted
    assert log =~ "EhosEnvironment production waits for the next round"
    refute_received {:passed, _task}
  end

  test "a watch event runs where it is", %{opts: opts} do
    for action <- [:add, :modify, :delete] do
      assert Detached.call(pass(action), opts) == pass(action)
    end

    refute_received {:passed, _task}
  end

  test "a periodic pass of a controller that does nothing on one runs where it is", %{opts: opts} do
    assert Detached.call(pass(:reconcile, OwnedController), opts) ==
             pass(:reconcile, OwnedController)
  end

  test "a pass already in its task runs on", %{opts: opts} do
    detached = pass(:reconcile, EnvironmentController, %{detached: true})
    assert Detached.call(detached, opts) == detached
  end
end
