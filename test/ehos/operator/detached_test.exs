defmodule Ehos.Operator.DetachedTest do
  # D-173: a periodic pass runs in a task of its own, so bonny's 5-second bound on its periodic list
  # never kills it, and stops with the operator's supervisor; a watch event, and a pass of a
  # controller that does nothing on a periodic one, run where they are.
  use ExUnit.Case, async: true

  alias Bonny.Axn
  alias Ehos.Operator.{Detached, EnvironmentController, OwnedController}

  @moduletag evidence: "D-173"

  setup context do
    supervisor = start_supervised!({Task.Supervisor, max_children: context[:max_children] || 10})

    # Bonny registers its supervisor of the operator under the operator's name, on the leader only.
    owner = start_supervised!({Task, fn -> Process.sleep(:infinity) end})
    Process.register(owner, Ehos.PassingOperator)

    %{owner: owner, opts: Detached.init(supervisor: supervisor, wait: 100)}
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
    # The wait ends when the task does: a long one only keeps a slow machine from failing this.
    result = Detached.call(pass(:reconcile), Keyword.put(opts, :wait, 1_000))

    assert result.halted
    assert_received {:passed, task}
    assert task != self()
    assert_received {:after, ^task}
  end

  test "a periodic pass slower than the wait goes on after the step has given it back", %{
    opts: opts
  } do
    # The pass is held until the test lets it go, so it still runs when the step gives it back. The
    # step must give it back after its own wait, 100 ms here: a step that waited for the pass would
    # fail this bound, well short of bonny's 5 seconds, rather than hang the test.
    held = pass(:reconcile, EnvironmentController, %{hold: true})
    result = Task.async(fn -> Detached.call(held, opts) end) |> Task.await(2_000)

    assert result.halted
    assert_receive {:passed, task}
    refute_received {:after, _task}

    send(task, :release)
    assert_receive {:after, ^task}
  end

  test "a pass stops with the operator's supervisor, so a replica that loses its lease writes nothing",
       %{owner: owner, opts: opts} do
    Detached.call(pass(:reconcile, EnvironmentController, %{hold: true}), opts)
    assert_receive {:passed, task}
    ref = Process.monitor(task)

    # The pass is held, so only the supervisor's end can stop it.
    Process.exit(owner, :shutdown)

    assert_receive {:DOWN, ^ref, :process, ^task, :shutdown}
    refute_received {:after, ^task}
  end

  test "a pass is not run where no supervisor of the operator is registered", %{
    owner: owner,
    opts: opts
  } do
    Process.unregister(Ehos.PassingOperator)

    {result, log} = ExUnit.CaptureLog.with_log(fn -> Detached.call(pass(:reconcile), opts) end)

    assert result.halted
    assert log =~ "EhosEnvironment production is not passed over"
    refute_received {:passed, _task}
    assert Process.alive?(owner)
  end

  test "a pass whose task crashes is given back halted, and the crash is the task's", %{
    opts: opts
  } do
    {result, _log} =
      ExUnit.CaptureLog.with_log(fn ->
        Detached.call(pass(:reconcile, EnvironmentController, %{crash: true}), opts)
      end)

    assert result.halted
    assert_receive {:passed, _task}
    refute_received {:after, _task}
  end

  @tag max_children: 0
  test "a periodic pass is dropped until the next round when too many run at once", %{
    opts: opts
  } do
    {result, log} = ExUnit.CaptureLog.with_log(fn -> Detached.call(pass(:reconcile), opts) end)

    assert result.halted
    assert log =~ "EhosEnvironment production waits for the next periodic round"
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
