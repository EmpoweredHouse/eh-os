defmodule Ehos.Licensing.RegistrationTest do
  # D-212 (#2607): the installation registers by the device authorization grant against a server
  # that answers from the protocol's examples, and keeps the CE license the last poll brings.
  use Ehos.DataCase, async: false, group: :licensing

  import Ehos.LicensingFixtures, only: [governance_decisions: 1]
  import Hammox

  alias Ehos.ClockMock
  alias Ehos.Licensing.{ClientImpl, ClientMock, Node, Registration, ReleaseMock, Report, Store}
  alias Ehos.LicensingFakeServer, as: FakeServer
  alias Ehos.LicensingProtocolExamples, as: Examples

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

  test "registration asks for a code, polls until the license comes, slows down, and keeps it" do
    # The node the poll runs on, told of the license it keeps.
    start_supervised!({Node, keys: FakeServer.keys(), features: []})

    server =
      FakeServer.start([
        "01-device-authorization",
        "02-token-pending",
        "03-token-slow-down",
        "06-token-success"
      ])

    t0 = time("01-device-authorization")
    opts = [plug: FakeServer.plug(server)]

    assert {:ok, registration} = Registration.start(@server, nil, t0, opts)
    assert registration.user_code == "KQTR-WMZB"
    assert registration.state == :pending

    # Not before the interval.
    assert Registration.poll(@server, t0 + 1, opts) == {:wait, 4}
    assert Registration.poll(@server, t0 + 5, opts) == {:wait, 5}
    # `slow_down` adds 5 seconds to the interval, for this poll and those after.
    assert Registration.poll(@server, t0 + 10, opts) == {:wait, 10}
    assert Registration.poll(@server, t0 + 15, opts) == {:wait, 5}
    # The read due at start is made now, so none is due when the license comes.
    refute Node.in_force?()
    assert Registration.poll(@server, t0 + 60, opts) == {:done, :registered}
    assert Node.in_force?()
    assert Registration.poll(@server, t0 + 70, opts) == :idle

    assert Store.registration().state == :registered
    assert {:ok, %{edition: :ce, report: 7}} = Report.reporting(t0 + 60)
    assert length(FakeServer.requests(server)) == 4
    # D-266: the license the poll keeps, no person decided at that moment.
    assert governance_decisions("license.receive") == [%{"from" => "registration"}]
  end

  test "a refused registration, and a code that ends, leave the installation unregistered" do
    for {name, state} <- [{"04-token-denied", :denied}, {"05-token-expired", :expired}] do
      server = FakeServer.start(["01-device-authorization", name])
      t0 = time("01-device-authorization")
      opts = [plug: FakeServer.plug(server)]

      assert {:ok, _registration} = Registration.start(@server, nil, t0, opts)
      assert Registration.poll(@server, t0 + 5, opts) == {:done, state}
      assert Store.registration().state == state
      assert Report.reporting(t0 + 5) == {:error, :unregistered}
    end
  end

  test "a code past its end is not polled" do
    server = FakeServer.start(["01-device-authorization"])
    t0 = time("01-device-authorization")
    opts = [plug: FakeServer.plug(server)]

    assert {:ok, _registration} = Registration.start(@server, nil, t0, opts)
    assert Registration.poll(@server, t0 + 900, opts) == {:done, :expired}
    assert length(FakeServer.requests(server)) == 1
  end

  test "a server that does not answer a poll is polled again after the interval" do
    server = FakeServer.start(["01-device-authorization"])
    t0 = time("01-device-authorization")

    assert {:ok, _registration} =
             Registration.start(@server, nil, t0, plug: FakeServer.plug(server))

    refused = [plug: &Req.Test.transport_error(&1, :econnrefused)]
    assert Registration.poll(@server, t0 + 5, refused) == {:wait, 5}
    assert Store.registration().state == :pending
    assert Registration.poll(@server, t0 + 6, refused) == {:wait, 4}
  end

  test "a poll that takes past the interval is not polled again by another node meanwhile" do
    server = FakeServer.start(["01-device-authorization", "06-token-success"])
    t0 = time("01-device-authorization")
    opts = [plug: FakeServer.plug(server)]
    assert {:ok, _registration} = Registration.start(@server, nil, t0, opts)
    test = self()

    # While this poll's call is open, 9 seconds in, another node's tick looks for a due poll.
    mock_token(fn server, form, opts ->
      send(test, {:meanwhile, Registration.poll(@server, t0 + 14, opts)})
      ClientImpl.token(server, form, opts)
    end)

    assert Registration.poll(@server, t0 + 5, opts) == {:done, :registered}
    assert_received {:meanwhile, {:wait, 11}}
    assert length(FakeServer.requests(server)) == 2
  end

  test "a poll that waited for the lock claims from when it took the lock" do
    server = FakeServer.start(["01-device-authorization", "06-token-success"])
    t0 = time("01-device-authorization")
    opts = [plug: FakeServer.plug(server)]
    assert {:ok, _registration} = Registration.start(@server, nil, t0, opts)
    test = self()

    # 8 seconds pass while this node waits for the lock; then its call is open.
    {:ok, ticks} = Agent.start_link(fn -> [0, 8_000] end)
    stub(ClockMock, :monotonic_ms, fn -> Agent.get_and_update(ticks, &monotonic/1) end)

    mock_token(fn server, form, opts ->
      send(test, {:claimed, Store.registration().next_poll_at})
      ClientImpl.token(server, form, opts)
    end)

    assert Registration.poll(@server, t0 + 5, opts) == {:done, :registered}
    assert_received {:claimed, claimed}
    assert claimed == t0 + 5 + 8 + 20
  end

  test "a new code replaces only the code that the person saw" do
    server = FakeServer.start(["01-device-authorization"])
    t0 = time("01-device-authorization")
    opts = [plug: FakeServer.plug(server)]
    assert {:ok, %{user_code: "KQTR-WMZB"}} = Registration.start(@server, nil, t0, opts)

    # Another person's code waits: a page that showed no code, or another code, replaces none.
    mock_device_authorization(2)

    for seen <- [nil, "WDJB-MJHT"] do
      assert Registration.start(@server, nil, t0, replaces: seen) == {:error, :replaced}
      assert %{user_code: "KQTR-WMZB", state: :pending} = Store.registration()
    end

    # The code that the page showed, or a start that names none, as ehosctl's, replaces it.
    mock_device_authorization(2)

    assert {:ok, %{user_code: "BCDF-GHJK"}} =
             Registration.start(@server, nil, t0, replaces: "KQTR-WMZB")

    assert {:ok, %{user_code: "BCDF-GHJK"}} = Registration.start(@server, nil, t0, [])
  end

  test "a code that ended is replaced by a page that showed no code" do
    server = FakeServer.start(["01-device-authorization", "04-token-denied"])
    t0 = time("01-device-authorization")
    opts = [plug: FakeServer.plug(server)]
    assert {:ok, _registration} = Registration.start(@server, nil, t0, opts)
    assert Registration.poll(@server, t0 + 5, opts) == {:done, :denied}
    mock_device_authorization(1)

    assert {:ok, %{user_code: "BCDF-GHJK", state: :pending}} =
             Registration.start(@server, nil, t0 + 6, replaces: nil)
  end

  test "an answer for a code that a new code replaced meanwhile changes no license" do
    start_supervised!({Node, keys: FakeServer.keys(), features: []})
    server = FakeServer.start(["01-device-authorization", "06-token-success"])
    t0 = time("01-device-authorization")
    opts = [plug: FakeServer.plug(server)]
    assert {:ok, _registration} = Registration.start(@server, nil, t0, opts)

    # While this poll's call is open, an administrator starts again with a new code.
    mock_token(fn server, form, opts ->
      mock_device_authorization(1)
      assert {:ok, _new} = Registration.start(@server, nil, t0 + 6, replaces: "KQTR-WMZB")
      ClientImpl.token(server, form, opts)
    end)

    assert Registration.poll(@server, t0 + 5, opts) == :idle
    assert Store.licenses() == []
    refute Node.in_force?()
    assert %{user_code: "BCDF-GHJK", state: :pending} = Store.registration()
  end

  test "a code past its end that no node polled since is replaced by a page that showed it ended" do
    server = FakeServer.start(["01-device-authorization"])
    t0 = time("01-device-authorization")
    opts = [plug: FakeServer.plug(server)]
    assert {:ok, _registration} = Registration.start(@server, nil, t0, opts)
    mock_device_authorization(1)

    assert {:ok, %{user_code: "BCDF-GHJK"}} =
             Registration.start(@server, nil, t0 + 900, replaces: nil)
  end

  test "an answer that brings the license keeps it, though another node found the code ended" do
    start_supervised!({Node, keys: FakeServer.keys(), features: []})
    server = FakeServer.start(["01-device-authorization", "06-token-success"])
    t0 = time("01-device-authorization")
    opts = [plug: FakeServer.plug(server)]
    assert {:ok, _registration} = Registration.start(@server, nil, t0, opts)

    mock_token(fn server, form, opts ->
      :ok = Store.registration_changed(Store.registration().device_code, state: :expired)
      ClientImpl.token(server, form, opts)
    end)

    assert Registration.poll(@server, t0 + 5, opts) == {:done, :registered}
    assert Node.in_force?()
    assert Store.registration().state == :registered
  end

  test "any answer for a code that a new code replaced meanwhile answers that none waits" do
    server = FakeServer.start(["01-device-authorization", "04-token-denied"])
    t0 = time("01-device-authorization")
    opts = [plug: FakeServer.plug(server)]
    assert {:ok, _registration} = Registration.start(@server, nil, t0, opts)

    mock_token(fn server, form, opts ->
      mock_device_authorization(1)
      assert {:ok, _new} = Registration.start(@server, nil, t0 + 6, [])
      ClientImpl.token(server, form, opts)
    end)

    assert Registration.poll(@server, t0 + 5, opts) == :idle
    assert %{user_code: "BCDF-GHJK", state: :pending} = Store.registration()
  end

  defp monotonic([t]), do: {t, [t]}
  defp monotonic([t | rest]), do: {t, rest}

  defp mock_token(token), do: expect(ClientMock, :token, token)

  defp mock_device_authorization(times) do
    expect(ClientMock, :device_authorization, times, fn @server, _form, _opts ->
      {:ok,
       %{
         device_code: "device-code-2",
         user_code: "BCDF-GHJK",
         verification_uri: "#{@server}/register",
         verification_uri_complete: "#{@server}/register?code=BCDF-GHJK",
         expires_in: 900,
         interval: 5
       }}
    end)
  end

  defp time(name), do: FakeServer.example(name)["time"]
end
