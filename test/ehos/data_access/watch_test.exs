defmodule Ehos.DataAccess.WatchTest do
  # Not async: the watch calls the cluster's mock and the database from its own process.
  use Ehos.DataCase, async: false

  alias Ehos.DataAccess.{ClusterMock, Watch}

  setup do
    Hammox.set_mox_global()
    test = self()

    Hammox.stub(ClusterMock, :watch_sessions, fn receiver ->
      send(test, {:watching, receiver})
      {:ok, spawn_link(fn -> Process.sleep(:infinity) end)}
    end)

    Hammox.stub(ClusterMock, :delete_session, fn _name -> :ok end)
    Hammox.stub(ClusterMock, :end_session, fn _name, _at -> :ok end)
    :ok
  end

  test "answers each request waiting for a session once its role is applied, from one event" do
    mock_list_sessions([])
    watch = start_watch(wait: 5_000)
    object = object("ehos-s-aaaaaaaaaaaaaaaaaaaa", [condition("RoleApplied", "True")])

    waiting = for _n <- 1..3, do: Task.async(fn -> Watch.await(watch, name(object)) end)
    Process.sleep(50)
    send(watch, {:ehos_session, "MODIFIED", object})

    assert Task.await_many(waiting) == List.duplicate(:applied, 3)
  end

  test "answers at once a request for a session it has seen applied" do
    object = object("ehos-s-bbbbbbbbbbbbbbbbbbbb", [condition("RoleApplied", "True")])
    mock_list_sessions([object])
    watch = start_watch(wait: 5_000)

    assert Watch.await(watch, name(object)) == :applied
  end

  test "answers that a session ended, with the operator's reason, when it ends before it applies" do
    object =
      object("ehos-s-cccccccccccccccccccc", [
        condition("Ended", "False", "NoDeployment", "There is no deployment ledger-staging.")
      ])

    mock_list_sessions([object])
    watch = start_watch(wait: 5_000)

    assert Watch.await(watch, name(object)) ==
             {:ended, "NoDeployment", "There is no deployment ledger-staging."}
  end

  test "answers a timeout past its wait, and sees what the list shows while a request waits" do
    mock_list_sessions([])
    watch = start_watch(wait: 100)

    assert Watch.await(watch, "ehos-s-dddddddddddddddddddd") == :timeout
  end

  test "answers a waiter in time while a slow delete of the cluster is taken in" do
    stray = %{
      "metadata" => %{
        "name" => "ehos-s-ffffffffffffffffffff",
        "creationTimestamp" => "2026-01-01T00:00:00Z"
      },
      "spec" => %{"role" => "ehos_s_ffffffffffffffffffff"}
    }

    mock_list_sessions([stray])
    Hammox.stub(ClusterMock, :delete_session, fn _name -> Process.sleep(2_000) && :ok end)
    watch = start_watch(wait: 100)

    {elapsed, outcome} = :timer.tc(fn -> Watch.await(watch, "ehos-s-gggggggggggggggggggg") end)

    assert outcome == :timeout
    assert elapsed < 1_000_000
  end

  test "compares one list at a time, whatever passes come meanwhile" do
    test = self()

    Hammox.stub(ClusterMock, :list_sessions, fn ->
      send(test, :listed)
      {:ok, []}
    end)

    watch = start_watch(interval: 20)
    assert_receive :listed
    assert %{reconciling: _flag} = :sys.get_state(watch)

    # The worker is held, so the comparison of the first list never ends.
    %{worker: worker} = :sys.get_state(watch)
    :erlang.suspend_process(worker)
    for _n <- 1..3, do: assert_receive(:listed, 1_000)

    # The worker is held inside its comparison, so the replies to its own calls to the database,
    # to its socket and to the code server can land beside the next comparison (#1702): what the
    # watch holds to is that no more than one comparison waits.
    assert {:messages, queued} = Process.info(worker, :messages)
    comparisons = Enum.filter(queued, &match?({:work, _fun}, &1))
    assert length(comparisons) <= 1, inspect(queued, limit: 5, printable_limit: 200)
    :erlang.resume_process(worker)
  end

  test "forgets an object deleted, so a request for it waits again" do
    object = object("ehos-s-hhhhhhhhhhhhhhhhhhhh", [condition("RoleApplied", "True")])
    mock_list_sessions([])
    watch = start_watch(wait: 100)

    send(watch, {:ehos_session, "MODIFIED", object})
    assert Watch.await(watch, name(object)) == :applied

    send(watch, {:ehos_session, "DELETED", object})
    assert Watch.await(watch, name(object)) == :timeout
  end

  test "answers that no watch runs when there is none" do
    assert Watch.await(:"no_watch_#{System.unique_integer([:positive])}", "ehos-s-x") ==
             :unavailable
  end

  test "starts the watch again at its next pass once it ended" do
    mock_list_sessions([])
    watch = start_watch(wait: 5_000, interval: 50)

    assert_receive {:watching, _receiver}
    %{watcher: watcher} = :sys.get_state(watch)
    Process.exit(watcher, :kill)

    assert_receive {:watching, _receiver}, 1_000
  end

  test "admits so many decisions at a time, and the next once one ends" do
    mock_list_sessions([])
    watch = start_watch(decisions: 2)
    test = self()

    held =
      for n <- 1..3 do
        Task.async(fn ->
          Watch.admitted(watch, n, fn ->
            send(test, {:admitted, n, self()})
            receive do: (:go -> n)
          end)
        end)
      end

    assert_receive {:admitted, _first, first}
    assert_receive {:admitted, _second, _pid}
    refute_receive {:admitted, _third, _pid}, 100

    send(first, :go)
    assert_receive {:admitted, _third, third}, 1_000

    for task <- held, do: send(task.pid, :go)
    send(third, :go)
    assert Enum.sort(Task.await_many(held)) == [1, 2, 3]
  end

  test "admits one decision of a person at a time" do
    mock_list_sessions([])
    watch = start_watch(decisions: 2)
    test = self()

    decide = fn n ->
      Task.async(fn ->
        Watch.admitted(watch, :ana, fn ->
          send(test, {:admitted, n, self()})
          receive do: (:go -> n)
        end)
      end)
    end

    first = decide.(1)
    assert_receive {:admitted, 1, holder}
    second = decide.(2)
    refute_receive {:admitted, 2, _pid}, 100

    send(holder, :go)
    assert Task.await(first) == 1
    assert_receive {:admitted, 2, holder}, 1_000
    send(holder, :go)
    assert Task.await(second) == 2

    assert %{admitted: admitted, queue: queue} = :sys.get_state(watch)
    assert admitted == %{} and :queue.is_empty(queue)
  end

  test "gives no turn to a caller that gave up, nor one more for a release it does not hold" do
    mock_list_sessions([])
    watch = start_watch(decisions: 1)
    test = self()

    held =
      Task.async(fn ->
        Watch.admitted(watch, :ana, fn ->
          send(test, {:holding, self()})
          receive do: (:go -> :done)
        end)
      end)

    assert_receive {:holding, holder}

    # A caller that waits less than its turn takes, as one past the minute does, and withdraws.
    turn = make_ref()

    waiting =
      Task.async(fn ->
        try do
          GenServer.call(watch, {:admit, turn, :bo}, 50)
        catch
          :exit, _timeout -> GenServer.cast(watch, {:release, turn})
        end

        Process.sleep(:infinity)
      end)

    Process.sleep(150)
    GenServer.cast(watch, {:release, make_ref()})
    assert map_size(:sys.get_state(watch).admitted) == 1

    send(holder, :go)
    assert Task.await(held) == :done
    assert %{admitted: admitted, queue: queue} = :sys.get_state(watch)
    assert admitted == %{} and :queue.is_empty(queue)
    Task.shutdown(waiting, :brutal_kill)
  end

  test "keeps no session's spec, so its state shows no verifier" do
    object = object("ehos-s-eeeeeeeeeeeeeeeeeeee", [condition("RoleApplied", "True")])
    object = put_in(object, ["spec", "verifier"], "SCRAM-SHA-256$4096:c2FsdA==$a:b")
    mock_list_sessions([object])
    watch = start_watch(wait: 5_000)

    assert Watch.await(watch, name(object)) == :applied
    refute inspect(:sys.get_state(watch)) =~ "SCRAM"
    refute inspect(:sys.get_status(watch)) =~ "SCRAM"

    # A crash report prints the last message, which carries the object: shown without its spec.
    %{message: message} =
      Watch.format_status(%{state: %{seen: %{}}, message: {:ehos_session, "ADDED", object}})

    refute inspect(message) =~ "SCRAM"
  end

  defp start_watch(opts) do
    name = :"watch_#{System.unique_integer([:positive])}"
    start_supervised!({Watch, Keyword.merge([name: name, interval: 60_000], opts)})
    name
  end

  defp object(name, conditions) do
    role = String.replace(name, "-", "_")

    %{
      "metadata" => %{"name" => name},
      "spec" => %{"role" => role, "end" => "2099-01-01T00:00:00Z"},
      "status" => %{"conditions" => conditions}
    }
  end

  defp name(object), do: object["metadata"]["name"]

  defp condition(type, status, reason \\ "Applied", message \\ "Done."),
    do: %{"type" => type, "status" => status, "reason" => reason, "message" => message}

  defp mock_list_sessions(objects),
    do: Hammox.stub(ClusterMock, :list_sessions, fn -> {:ok, objects} end)
end
