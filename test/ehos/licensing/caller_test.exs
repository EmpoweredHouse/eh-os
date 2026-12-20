defmodule Ehos.Licensing.CallerTest do
  # D-212 (#2607): the process on each node polls a pending registration when it is due, calls
  # nothing with no license server, and outlives a call that raises.
  use Ehos.DataCase, async: false, group: :licensing

  import ExUnit.CaptureLog
  import Hammox

  alias Ehos.ClockMock

  alias Ehos.Licensing.{
    Answer,
    Caller,
    ClientImpl,
    ClientMock,
    Registration,
    ReleaseMock,
    ServerMock,
    Store
  }

  alias Ehos.LicensingFakeServer, as: FakeServer
  alias Ehos.LicensingProtocolExamples, as: Examples
  alias Ehos.Repo

  @moduletag evidence: "D-212"

  @server Examples.server()

  setup :verify_on_exit!

  setup do
    :ok = FakeServer.install_identity!()
    stub(ReleaseMock, :keys, &FakeServer.keys/0)
    stub(ReleaseMock, :features, fn -> [] end)
    stub_with(ClientMock, ClientImpl)
    :ok
  end

  test "a poke polls the pending registration, and the installation keeps the license it brings" do
    server = FakeServer.start(["01-device-authorization", "06-token-success"])
    opts = [plug: FakeServer.plug(server)]
    t0 = time("01-device-authorization")
    assert {:ok, _registration} = Registration.start(@server, nil, t0, opts)

    caller = started(opts)
    stub(ServerMock, :address, fn -> @server end)
    stub(ClockMock, :utc_now, fn -> DateTime.from_unix!(t0 + 5) end)

    assert poked(caller) == :ok
    assert Store.registration().state == :registered
    assert length(FakeServer.requests(server)) == 2
  end

  test "with no license server, a poke calls nothing" do
    server = FakeServer.start(["01-device-authorization"])
    opts = [plug: FakeServer.plug(server)]
    t0 = time("01-device-authorization")
    assert {:ok, _registration} = Registration.start(@server, nil, t0, opts)

    caller = started(opts)
    stub(ServerMock, :address, fn -> nil end)
    stub(ClockMock, :utc_now, fn -> DateTime.from_unix!(t0 + 5) end)

    assert poked(caller) == :ok
    assert Store.registration().state == :pending
    assert length(FakeServer.requests(server)) == 1
  end

  test "a poll that raises is logged, the report is still sent, and the process stays" do
    server = FakeServer.start(["01-device-authorization"])
    t0 = time("01-device-authorization")
    registered = FakeServer.example("06-token-success")
    hold(registered["response"]["body"]["access_token"], registered["time"])
    :ok = Store.report_changed(next_at: t0)
    test = self()

    assert {:ok, _registration} =
             Registration.start(@server, nil, t0, plug: FakeServer.plug(server))

    caller = started([])
    stub(ServerMock, :address, fn -> @server end)
    stub(ClockMock, :utc_now, fn -> DateTime.from_unix!(t0 + 5) end)
    mock_token(fn _server, _form, _opts -> raise ArgumentError, "the call raised" end)

    mock_report(fn _server, _report, _opts ->
      send(test, :reported)
      {:error, :unreachable}
    end)

    log = capture_log(fn -> assert poked(caller) == :ok end)

    assert log =~ "A call to the license server failed: ArgumentError"
    assert_received :reported
    assert Process.alive?(caller)
  end

  defp started(client) do
    caller = start_supervised!({Caller, name: nil, client: client})
    allow(ServerMock, self(), caller)
    allow(ClockMock, self(), caller)
    allow(ReleaseMock, self(), caller)
    allow(ClientMock, self(), caller)
    caller
  end

  # The cast is handled before the call that follows it.
  defp poked(caller) do
    :ok = Caller.poke(caller)
    _state = :sys.get_state(caller)
    :ok
  end

  defp mock_token(token), do: expect(ClientMock, :token, token)
  defp mock_report(report), do: expect(ClientMock, :report, report)

  defp hold(token, now) do
    {:ok, _summary} =
      Repo.transact(fn ->
        :ok = Store.lock()
        {:ok, Answer.licenses([token], nil, now, true)}
      end)
  end

  defp time(name), do: FakeServer.example(name)["time"]
end
