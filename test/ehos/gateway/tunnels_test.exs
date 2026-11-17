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

  test "a check reports each close until the governance plane acknowledges it", c do
    checker = :"checker_#{System.unique_integer([:positive])}"

    settings = %Settings{
      governance: "",
      governance_ca: "",
      token_file: "",
      certificate: "",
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

  # A check now, as its timer would run it, waited for.
  defp check(checker) do
    send(checker, :check)
    _state = :sys.get_state(checker)
    :ok
  end
end
