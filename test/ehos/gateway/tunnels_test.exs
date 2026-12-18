defmodule Ehos.Gateway.TunnelsTest do
  use Ehos.DataCase, async: false

  alias Ehos.Gateway.{Checker, GovernanceMock, Settings, Tunnels}

  setup do
    Hammox.set_mox_global()
    registry = :"tunnels_#{System.unique_integer([:positive])}"
    start_supervised!({Tunnels, name: registry})
    %{registry: registry}
  end

  test "lists the tunnels open here, and tells a session's own to close", c do
    test = self()

    for {tunnel, session} <- [{"t-1", "s-1"}, {"t-2", "s-1"}, {"t-3", "s-2"}] do
      spawn_link(fn ->
        :ok = Tunnels.reserve(c.registry, tunnel, 3)
        :ok = Tunnels.register(c.registry, tunnel, session)
        send(test, :registered)

        receive do
          {:session_ended, reason} -> send(test, {:ended, tunnel, reason})
        end
      end)
    end

    for _ <- 1..3, do: assert_receive(:registered)

    assert Tunnels.count(c.registry) == 3
    assert Enum.sort(Tunnels.open(c.registry)) == [{"t-1", "s-1"}, {"t-2", "s-1"}, {"t-3", "s-2"}]

    :ok = Tunnels.end_session(c.registry, "s-1", "ended")
    assert_receive {:ended, "t-1", "ended"}
    assert_receive {:ended, "t-2", "ended"}
    refute_receive {:ended, "t-3", _reason}, 50
  end

  describe "the places that bound the tunnels (#2229)" do
    test "upgrades that reserve together never hold more places than the bound", c do
      test = self()

      for n <- 1..50 do
        spawn_link(fn ->
          send(test, {:reserved, Tunnels.reserve(c.registry, "t-#{n}", 10)})
          Process.sleep(:infinity)
        end)
      end

      answers =
        for _ <- 1..50 do
          assert_receive {:reserved, answer}
          answer
        end

      assert Enum.frequencies(answers) == %{ok: 10, full: 40}
      assert Tunnels.count(c.registry) == 10
    end

    test "a place given back or whose process ended is free again", c do
      test = self()
      assert :ok = Tunnels.reserve(c.registry, "t-1", 1)
      assert :full = in_process(fn -> Tunnels.reserve(c.registry, "t-2", 1) end)

      :ok = Tunnels.release(c.registry)
      assert Tunnels.count(c.registry) == 0

      holder =
        spawn(fn ->
          send(test, {:reserved, Tunnels.reserve(c.registry, "t-3", 1)})
          Process.sleep(:infinity)
        end)

      assert_receive {:reserved, :ok}
      ref = Process.monitor(holder)
      Process.exit(holder, :kill)
      assert_receive {:DOWN, ^ref, :process, ^holder, :killed}

      assert :ok = await_reserved(c.registry, "t-4", 1, 50)
    end

    test "a place only reserved is counted, but neither listed open nor told to close", c do
      :ok = Tunnels.reserve(c.registry, "t-1", 2)
      assert Tunnels.count(c.registry) == 1
      assert Tunnels.open(c.registry) == []

      :ok = Tunnels.end_session(c.registry, "s-1", "ended")
      refute_received {:session_ended, _reason}

      :ok = Tunnels.register(c.registry, "t-1", "s-1")
      assert Tunnels.open(c.registry) == [{"t-1", "s-1"}]
    end
  end

  test "a check reports each close until the governance plane acknowledges it", c do
    checker = :"checker_#{System.unique_integer([:positive])}"

    settings = %Settings{
      governance: "",
      governance_ca: "",
      token_file: "",
      certificate: "",
      relay: "r",
      relay_port: 5433,
      replica: "g",
      port: 8443,
      health_port: 4001,
      max_tunnels: 500,
      connections_per_client: 20
    }

    start_supervised!(
      {Checker, settings: settings, interval: :timer.hours(1), name: checker, tunnels: c.registry}
    )

    closed = [%{tunnel: "t-9", session: "s-9"}]

    Hammox.expect(GovernanceMock, :check, fn _settings, [], ^closed, %DateTime{} ->
      {:error, :unavailable}
    end)

    Hammox.expect(GovernanceMock, :check, fn _settings, [], ^closed, %DateTime{} ->
      {:ok, %{close: [], acknowledged: ["t-9"]}}
    end)

    Hammox.expect(GovernanceMock, :check, fn _settings, [], [], %DateTime{} ->
      {:ok, %{close: [], acknowledged: []}}
    end)

    :ok = Checker.closed(checker, "t-9", "s-9")

    for _ <- 1..3, do: check(checker)
  end

  test "a check carries at most as many entries as a pod's most tunnels", c do
    checker = :"checker_#{System.unique_integer([:positive])}"

    settings = %Settings{
      governance: "",
      governance_ca: "",
      token_file: "",
      certificate: "",
      relay: "r",
      relay_port: 5433,
      replica: "g",
      port: 8443,
      health_port: 4001,
      max_tunnels: 500,
      connections_per_client: 20
    }

    start_supervised!(
      {Checker, settings: settings, interval: :timer.hours(1), name: checker, tunnels: c.registry}
    )

    test = self()

    Hammox.expect(GovernanceMock, :check, fn _settings, [], closed, %DateTime{} ->
      send(test, {:closed, length(closed)})
      {:error, :unavailable}
    end)

    for n <- 1..2_001, do: :ok = Checker.closed(checker, "t-#{n}", "s")
    check(checker)

    assert_received {:closed, 2_000}
  end

  test "a check keeps a share for closes when the pod holds its most tunnels", c do
    checker = :"checker_#{System.unique_integer([:positive])}"

    settings = %Settings{
      governance: "",
      governance_ca: "",
      token_file: "",
      certificate: "",
      relay: "r",
      relay_port: 5433,
      replica: "g",
      port: 8443,
      health_port: 4001,
      max_tunnels: 2_000,
      connections_per_client: 20
    }

    start_supervised!(
      {Checker, settings: settings, interval: :timer.hours(1), name: checker, tunnels: c.registry}
    )

    test = self()

    for n <- 1..2_000 do
      spawn_link(fn ->
        :ok = Tunnels.reserve(c.registry, "open-#{n}", 2_000)
        :ok = Tunnels.register(c.registry, "open-#{n}", "s")
        send(test, :registered)
        Process.sleep(:infinity)
      end)
    end

    for _ <- 1..2_000, do: assert_receive(:registered)

    Hammox.expect(GovernanceMock, :check, fn _settings, open, closed, %DateTime{} ->
      send(test, {:sizes, length(open), length(closed)})
      {:error, :unavailable}
    end)

    for n <- 1..600, do: :ok = Checker.closed(checker, "t-#{n}", "s")
    check(checker)

    assert_received {:sizes, 2_000, 500}

    # More closes than are answered, interval after interval: the closes kept stay bounded.
    for round <- 1..3 do
      for n <- 1..1_000, do: :ok = Checker.closed(checker, "r#{round}-#{n}", "s")

      Hammox.expect(GovernanceMock, :check, fn _settings, _open, closed, %DateTime{} ->
        {:ok, %{close: [], acknowledged: Enum.map(closed, & &1.tunnel)}}
      end)

      check(checker)
      assert map_size(:sys.get_state(checker).closed) <= 2_000
    end
  end

  test "tunnels asking whether their sessions ended share one check brought forward", c do
    # The brought-forward check runs when the test says, once all three have asked.
    checker = start_checker(c.registry, ask_delay: :timer.hours(1))
    test = self()

    tunnels =
      for {tunnel, session} <- [{"t-1", "s-ended"}, {"t-2", "s-ended"}, {"t-3", "s-live"}],
          do: asking_tunnel(c.registry, checker, tunnel, session, test)

    Hammox.expect(GovernanceMock, :check, fn _settings, open, [], %DateTime{} ->
      send(test, {:open, Enum.sort_by(open, & &1.tunnel)})
      {:ok, %{close: [{"s-ended", "ended"}], acknowledged: []}}
    end)

    for tunnel <- tunnels, do: send(tunnel, :ask)
    for tunnel <- ["t-1", "t-2", "t-3"], do: assert_receive({:asked, ^tunnel})
    assert await_asking(checker, 3, 100) == 3
    send(checker, :early_check)

    assert_receive {:answer, "t-1", {:session_ended, "ended"}}
    assert_receive {:answer, "t-2", {:session_ended, "ended"}}
    assert_receive {:answer, "t-3", :not_ended}

    assert_received {:open,
                     [
                       %{tunnel: "t-1", session: "s-ended"},
                       %{tunnel: "t-2", session: "s-ended"},
                       %{tunnel: "t-3", session: "s-live"}
                     ]}

    # One check answered all three; the interval's next check finds none asking.
    assert :sys.get_state(checker).asking == %{}
    Hammox.verify!()
  end

  test "a tunnel asking is told its session has not ended when the governance plane does not answer",
       c do
    checker = start_checker(c.registry)
    tunnel = asking_tunnel(c.registry, checker, "t-1", "s-1", self())

    Hammox.expect(GovernanceMock, :check, fn _settings, [_open], [], %DateTime{} ->
      {:error, :unavailable}
    end)

    send(tunnel, :ask)

    assert_receive {:answer, "t-1", :not_ended}
  end

  test "the interval's check answers a tunnel asking before the brought-forward one runs", c do
    checker = start_checker(c.registry, ask_delay: :timer.hours(1))
    tunnel = asking_tunnel(c.registry, checker, "t-1", "s-1", self())

    Hammox.expect(GovernanceMock, :check, fn _settings, [_open], [], %DateTime{} ->
      {:ok, %{close: [{"s-1", "revoked"}], acknowledged: []}}
    end)

    pid = GenServer.whereis(checker)

    # The checker holds the tunnel's question before the interval's check runs: the tunnel asks
    # in a cast of its own, which may reach the checker after the test's next message.
    send(tunnel, :ask)
    assert_receive {:asked, "t-1"}
    assert await_asking(checker, 1, 100) == 1
    check(checker)

    assert_receive {:answer, "t-1", {:session_ended, "revoked"}}

    # The brought-forward check, when it comes, has nothing to ask and sets no other. A second
    # call to the governance plane would end the checker, and its supervisor would start another.
    send(checker, :early_check)
    assert %{asking: asking, early: nil} = :sys.get_state(checker)
    assert asking == %{}
    assert GenServer.whereis(checker) == pid
    Hammox.verify!()
  end

  test "a check brought forward runs no sooner than the spacing after the last check ended", c do
    checker = start_checker(c.registry, spacing: 300)
    test = self()

    Hammox.expect(GovernanceMock, :check, 2, fn _settings, _open, [], %DateTime{} ->
      send(test, {:checked, System.monotonic_time(:millisecond)})
      {:ok, %{close: [], acknowledged: []}}
    end)

    first = asking_tunnel(c.registry, checker, "t-1", "s-1", test)
    send(first, :ask)
    assert_receive {:checked, _at}
    assert_receive {:answer, "t-1", :not_ended}
    ended = :sys.get_state(checker).last_check

    second = asking_tunnel(c.registry, checker, "t-2", "s-2", test)
    send(second, :ask)
    assert_receive {:checked, again}, 1_000
    assert_receive {:answer, "t-2", :not_ended}

    assert again >= ended + 300
  end

  test "a check brought forward waits out the spacing after an interval's check that ran first",
       c do
    checker = start_checker(c.registry, ask_delay: :timer.hours(1), spacing: 300)
    test = self()

    Hammox.expect(GovernanceMock, :check, 2, fn _settings, _open, [], %DateTime{} ->
      send(test, {:checked, System.monotonic_time(:millisecond)})
      {:ok, %{close: [], acknowledged: []}}
    end)

    # The first question sets the timer; the interval's check answers it before the timer fires,
    # and the second question waits on the same timer. The test fires that timer itself, so a
    # slow machine cannot let it run before the interval's check.
    first = asking_tunnel(c.registry, checker, "t-1", "s-1", test)
    send(first, :ask)
    assert_receive {:asked, "t-1"}
    assert await_asking(checker, 1, 100) == 1
    check(checker)
    assert_receive {:checked, _at}
    assert_receive {:answer, "t-1", :not_ended}
    ended = :sys.get_state(checker).last_check

    second = asking_tunnel(c.registry, checker, "t-2", "s-2", test)
    send(second, :ask)
    assert_receive {:asked, "t-2"}
    assert await_asking(checker, 1, 100) == 1
    send(checker, :early_check)
    assert_receive {:checked, again}, 1_000
    assert_receive {:answer, "t-2", :not_ended}

    assert again >= ended + 300
  end

  defp start_checker(registry, opts \\ []) do
    checker = :"checker_#{System.unique_integer([:positive])}"

    settings = %Settings{
      governance: "",
      governance_ca: "",
      token_file: "",
      certificate: "",
      relay: "r",
      relay_port: 5433,
      replica: "g",
      port: 8443,
      health_port: 4001,
      max_tunnels: 500,
      connections_per_client: 20
    }

    defaults = [settings: settings, interval: :timer.hours(1), ask_delay: 20, tunnels: registry]
    start_supervised!({Checker, [name: checker] ++ Keyword.merge(defaults, opts)})

    checker
  end

  # A registered tunnel that asks the check when told to, and passes the answer on to the test.
  defp asking_tunnel(registry, checker, tunnel, session, test) do
    pid =
      spawn_link(fn ->
        :ok = Tunnels.reserve(registry, tunnel, 500)
        :ok = Tunnels.register(registry, tunnel, session)
        send(test, {:registered, tunnel})

        receive do
          :ask -> :ok = Checker.ask(checker, session)
        end

        send(test, {:asked, tunnel})

        receive do
          answer -> send(test, {:answer, tunnel, answer})
        end
      end)

    assert_receive {:registered, ^tunnel}
    pid
  end

  # A check now, as its timer would run it, waited for.
  defp check(checker) do
    send(checker, :check)
    _state = :sys.get_state(checker)
    :ok
  end

  defp in_process(fun) do
    task = Task.async(fun)
    Task.await(task)
  end

  # The registry hears of a holder's end a moment after the holder's monitor does.
  # A tunnel's question is a cast from its own process, so its `{:asked, _}` to the test does not
  # order the cast before the test's next message to the checker.
  defp await_asking(checker, count, tries) do
    case map_size(:sys.get_state(checker).asking) do
      held when held < count and tries > 0 ->
        Process.sleep(10)
        await_asking(checker, count, tries - 1)

      held ->
        held
    end
  end

  defp await_reserved(registry, tunnel, bound, tries) do
    case Tunnels.reserve(registry, tunnel, bound) do
      :full when tries > 0 ->
        Process.sleep(10)
        await_reserved(registry, tunnel, bound, tries - 1)

      answer ->
        answer
    end
  end
end
