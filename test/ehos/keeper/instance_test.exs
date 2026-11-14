defmodule Ehos.Keeper.InstanceTest do
  # D-171, D-178: the keeper holds one connection to every pod its instance's headless Service
  # answers, sweeps each at once and bounded, and leaves its connections as they are when the name
  # does not resolve. The connections and DNS are Hammox mocks; what a sweep runs on a pod is
  # the cluster test's (test/cluster/keeper_test.exs).
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Keeper.{Instance, PodsMock, PostgresMock, Settings}

  @moduletag evidence: "D-171"
  @moduletag :capture_log

  @primary {10, 42, 0, 7}
  @standby {10, 42, 0, 8}

  setup :verify_on_exit!

  # Each process closes its connections when it stops, after the test.
  setup do
    stub(PostgresMock, :close, fn _conn -> :ok end)
    :ok
  end

  setup do
    settings = %Settings{
      instances: ["shared"],
      certificates: "/etc/ehos/keeper",
      # Never on its own timer here: each test runs its passes with sweep/1.
      interval: :timer.hours(1),
      statement_timeout: 50
    }

    %{settings: settings}
  end

  test "connects to every pod of the instance, by address, and sweeps each", %{settings: settings} do
    test = self()
    mock_addresses(fn -> {:ok, [@primary, @standby]} end)

    expect(PostgresMock, :connect, 2, fn target ->
      send(test, {:connected, target})
      {:ok, conn(target.address)}
    end)

    stub(PostgresMock, :sweep, fn conn, 50 -> {:ok, swept_on(conn)} end)

    instance = start_instance(settings)

    assert Instance.sweep(instance) == %{
             @primary =>
               {:ok, %{ended: [%{pid: 7, role: "ehos_s_aaaaaaaaaaaaaaaaaaaa"}], dropped: []}},
             @standby => {:ok, %{ended: [%{pid: 8, role: nil}], dropped: []}}
           }

    for address <- [@primary, @standby] do
      assert_received {:connected,
                       %{
                         address: ^address,
                         server_name: "shared-r",
                         certificate_dir: "/etc/ehos/keeper/shared",
                         connect_timeout: 3_000
                       }}
    end
  end

  test "keeps a pod's connection across passes, opens one for a pod that joins, and closes one for a pod that is gone",
       %{settings: settings} do
    {:ok, answers} = Agent.start_link(fn -> [[@primary], [@primary, @standby], [@standby]] end)

    mock_addresses(fn ->
      {:ok, Agent.get_and_update(answers, fn [next | rest] -> {next, rest} end)}
    end)

    test = self()

    expect(PostgresMock, :connect, 2, fn target -> {:ok, conn(target.address)} end)
    stub(PostgresMock, :sweep, fn _conn, _timeout -> {:ok, %{ended: [], dropped: []}} end)

    stub(PostgresMock, :close, fn conn ->
      send(test, {:closed, conn})
      :ok
    end)

    instance = start_instance(settings)

    assert Map.keys(Instance.sweep(instance)) == [@primary]
    assert Map.keys(Instance.sweep(instance)) |> Enum.sort() == [@primary, @standby]
    assert Map.keys(Instance.sweep(instance)) == [@standby]
    assert_received {:closed, closed}
    assert closed == conn(@primary)
  end

  test "a pod that hangs holds no other pod's sweep", %{settings: settings} do
    mock_addresses(fn -> {:ok, [@primary, @standby]} end)
    stub(PostgresMock, :connect, fn target -> {:ok, conn(target.address)} end)

    stub(PostgresMock, :sweep, fn conn, _timeout ->
      if conn == conn(@primary), do: Process.sleep(:infinity)
      {:ok, %{ended: [], dropped: []}}
    end)

    instance = start_instance(settings)

    assert Instance.sweep(instance) == %{
             @primary => {:error, "it timed out"},
             @standby => {:ok, %{ended: [], dropped: []}}
           }
  end

  test "a sweep that fails is said, and the next pass sweeps again", %{settings: settings} do
    mock_addresses(fn -> {:ok, [@primary]} end)
    stub(PostgresMock, :connect, fn target -> {:ok, conn(target.address)} end)

    expect(PostgresMock, :sweep, fn _conn, _timeout -> {:error, "connection not available"} end)
    expect(PostgresMock, :sweep, fn _conn, _timeout -> {:ok, %{ended: [], dropped: []}} end)

    instance = start_instance(settings)

    assert Instance.sweep(instance) == %{@primary => {:error, "connection not available"}}
    assert Instance.sweep(instance) == %{@primary => {:ok, %{ended: [], dropped: []}}}
  end

  test "a name that does not resolve leaves the connections as they are", %{settings: settings} do
    {:ok, answers} = Agent.start_link(fn -> [{:ok, [@primary]}, {:error, :nxdomain}] end)
    mock_addresses(fn -> Agent.get_and_update(answers, fn [next | rest] -> {next, rest} end) end)

    expect(PostgresMock, :connect, fn target -> {:ok, conn(target.address)} end)
    stub(PostgresMock, :sweep, fn _conn, _timeout -> {:ok, %{ended: [], dropped: []}} end)

    instance = start_instance(settings)

    assert Map.keys(Instance.sweep(instance)) == [@primary]
    assert Map.keys(Instance.sweep(instance)) == [@primary]
  end

  test "a pod it cannot connect to is tried again at the next pass", %{settings: settings} do
    mock_addresses(fn -> {:ok, [@primary]} end)
    expect(PostgresMock, :connect, fn _target -> {:error, "certificate unknown"} end)
    expect(PostgresMock, :connect, fn target -> {:ok, conn(target.address)} end)
    stub(PostgresMock, :sweep, fn _conn, _timeout -> {:ok, %{ended: [], dropped: []}} end)

    instance = start_instance(settings)

    assert Instance.sweep(instance) == %{}
    assert Map.keys(Instance.sweep(instance)) == [@primary]
  end

  test "a connection that stops is forgotten, and made again at the next pass", %{
    settings: settings
  } do
    mock_addresses(fn -> {:ok, [@primary]} end)
    test = self()

    expect(PostgresMock, :connect, 2, fn _target ->
      pid = spawn_link(fn -> Process.sleep(:infinity) end)
      send(test, {:conn, pid})
      {:ok, pid}
    end)

    stub(PostgresMock, :sweep, fn _conn, _timeout -> {:ok, %{ended: [], dropped: []}} end)

    instance = start_instance(settings)
    Instance.sweep(instance)
    assert_received {:conn, first}

    ref = Process.monitor(first)
    Process.exit(first, :kill)
    assert_receive {:DOWN, ^ref, :process, ^first, :killed}
    # The process has the connection's exit before the pass: signals from two senders keep no
    # order between them.
    wait_until_forgotten(instance)
    Instance.sweep(instance)
    assert_received {:conn, second}
    assert second != first
  end

  defp wait_until_forgotten(instance) do
    if :sys.get_state(instance).conns != %{} do
      Process.sleep(10)
      wait_until_forgotten(instance)
    end
  end

  # Its own process, which the mocks are allowed to, and the tasks it sweeps in through it.
  defp start_instance(settings) do
    instance =
      start_supervised!(
        {Instance, instance: "shared", settings: settings, pods: PodsMock, postgres: PostgresMock}
      )

    allow(PodsMock, self(), instance)
    allow(PostgresMock, self(), instance)
    instance
  end

  # A pod's connection, as the test tells it apart: a process standing for it.
  defp conn(address) do
    case :persistent_term.get({__MODULE__, address}, nil) do
      nil ->
        pid = spawn(fn -> Process.sleep(:infinity) end)
        :persistent_term.put({__MODULE__, address}, pid)
        pid

      pid ->
        pid
    end
  end

  defp swept_on(conn) do
    if conn == conn(@primary),
      do: %{ended: [%{pid: 7, role: "ehos_s_aaaaaaaaaaaaaaaaaaaa"}], dropped: []},
      else: %{ended: [%{pid: 8, role: nil}], dropped: []}
  end

  defp mock_addresses(answer) do
    stub(PodsMock, :addresses, fn "ehos-pods-shared" -> answer.() end)
  end
end
