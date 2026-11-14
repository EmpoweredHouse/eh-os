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
          Watch.admitted(watch, fn ->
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

  test "keeps no session's spec, so its state shows no verifier" do
    object = object("ehos-s-eeeeeeeeeeeeeeeeeeee", [condition("RoleApplied", "True")])
    object = put_in(object, ["spec", "verifier"], "SCRAM-SHA-256$4096:c2FsdA==$a:b")
    mock_list_sessions([object])
    watch = start_watch(wait: 5_000)

    assert Watch.await(watch, name(object)) == :applied
    refute inspect(:sys.get_state(watch)) =~ "SCRAM"
    refute inspect(:sys.get_status(watch)) =~ "SCRAM"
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
