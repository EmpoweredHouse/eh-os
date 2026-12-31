defmodule Ehos.Licensing.ReportTest do
  # D-212 (#2607): the report against a server that answers from the protocol's examples: its body,
  # what its answer brings, the refusals it records, the bounds of the call, and one report from
  # two processes that stand for two governance nodes.
  #
  # Not async: two processes report at once, through the test's shared sandbox and global mocks.
  use Ehos.DataCase, async: false, group: :licensing

  import Ehos.LicensingFixtures, only: [governance_decisions: 1]
  import Hammox

  alias Ehos.Licensing.{
    Answer,
    ClientImpl,
    ClientMock,
    Queue,
    ReleaseMock,
    Report,
    Store,
    StoredLicense
  }

  alias Ehos.LicensingFakeServer, as: FakeServer
  alias Ehos.LicensingProtocolExamples, as: Examples
  alias Ehos.Repo

  @moduletag evidence: "D-212"
  # The refused statement and license are logged.
  @moduletag :capture_log

  @server Examples.server()
  @day 86_400
  @ce_jti "6f1d2c64-2a0e-4c55-9d0b-3b8f0f6c7a11"
  @ee_jti "b3e2a8d4-61f7-4f0a-8a8e-5c2d9e4f1b22"
  @digest "sha256:" <> String.duplicate("4e", 32)
  @commit "9b1f3c7d2e4a6b8c0d1e2f3a4b5c6d7e8f9a0b1c"

  setup :verify_on_exit!

  setup do
    Hammox.set_mox_global()
    :ok = FakeServer.install_identity!()
    stub(ReleaseMock, :keys, &FakeServer.keys/0)
    stub(ReleaseMock, :features, fn -> [] end)
    stub_with(ClientMock, ClientImpl)

    # The installation registered: it holds the CE license of the registration's last poll.
    registered = FakeServer.example("06-token-success")
    hold([registered["response"]["body"]["access_token"]], registered["time"])
    :ok
  end

  test "the full report says what the protocol lists, and an answer with nothing new changes nothing" do
    built_as(@digest, @commit)
    example = FakeServer.example("07-report-nothing-new")
    server = FakeServer.start(["07-report-nothing-new"])
    now = example["time"]
    version = Store.version()

    assert Report.run(@server, now, force: true, plug: FakeServer.plug(server)) == {:sent, :ok}

    [{"/api/v1/reports", body}] = FakeServer.requests(server)
    claims = claims(body)
    assert claims["license"] == @ce_jti
    assert claims["version"] == Ehos.Version.version()
    # D-249: which build runs, by its image's digest and its commit.
    assert {claims["image"], claims["commit"]} == {@digest, @commit}
    assert %{"applications" => _, "utility_services" => _, "environments" => _} = claims
    assert claims["features_in_use"] == []

    # The body kept is the one sent, byte for byte; the next report is due in 7 days.
    report = Store.report()
    assert {report.body, report.sent_at, report.result, report.failures} == {body, now, "ok", 0}
    assert report.next_at == now + 7 * @day
    assert Store.version() == version
  end

  # D-249: the minimum still says which build runs.
  test "with the report off, the body has only the license, EHOS's version, its image and its commit" do
    built_as(@digest, @commit)
    :ok = Store.report_changed(full: false)
    server = FakeServer.start(["08-report-minimal"])
    now = FakeServer.example("08-report-minimal")["time"]

    assert Report.run(@server, now, force: true, plug: FakeServer.plug(server)) == {:sent, :ok}

    [{"/api/v1/reports", body}] = FakeServer.requests(server)
    claims = claims(body)
    assert claims |> Map.keys() |> Enum.sort() == ~w(aud commit iat image iss jti license version)

    assert Map.take(claims, ~w(license version image commit)) ==
             %{
               "license" => @ce_jti,
               "version" => Ehos.Version.version(),
               "image" => @digest,
               "commit" => @commit
             }
  end

  # D-249: a process started without the chart, or an image built without its commit, still sends
  # both claims, so the body stays as the License page shows it.
  test "a build that names no digest and no commit sends both as null, full or minimal" do
    built_as(nil, nil)

    for {full, name} <- [{true, "07-report-nothing-new"}, {false, "08-report-minimal"}] do
      :ok = Store.report_changed(full: full)
      server = FakeServer.start([name])
      now = FakeServer.example(name)["time"]

      assert Report.run(@server, now, force: true, plug: FakeServer.plug(server)) == {:sent, :ok}

      [{"/api/v1/reports", body}] = FakeServer.requests(server)
      assert Map.take(claims(body), ~w(image commit)) == %{"image" => nil, "commit" => nil}, name
    end
  end

  test "an answer with a new EE license puts it in force" do
    now = report("09-report-new-license")

    assert {:ok, %{jti: @ee_jti, edition: :ee}} = Report.reporting(now)
    assert jtis() == Enum.sort([@ce_jti, @ee_jti])
  end

  # D-269: a license for all Enterprise features gains each new name at the next answer, under the
  # same jti, so a feature EHOS adds turns on with no new license.
  test "an answer that brings the EE license held signed again with a new name turns the feature on" do
    now = report("09-report-new-license")
    assert {:ok, %{jti: @ee_jti, features: []} = before} = Report.reporting(now)
    refute Queue.enabled?([before], "required_second_factor", now)

    now = report("29-report-license-gains-feature")

    assert jtis() == Enum.sort([@ce_jti, @ee_jti])
    assert {:ok, %{jti: @ee_jti, iat: iat} = signed_again} = Report.reporting(now)
    assert iat == before.iat
    assert Queue.enabled?([signed_again], "required_second_factor", now)

    # The stored row gains the name too, so the requirement's cover ends with the license (D-257).
    assert Repo.get_by!(StoredLicense, jti: @ee_jti).features == ["required_second_factor"]

    assert Ehos.Accounts.second_factor_cover_stored() ==
             {:ok, DateTime.from_unix!(signed_again.exp)}

    assert governance_decisions("license.receive") ==
             [%{"from" => "report"}, %{"from" => "report"}]
  end

  # D-269: two reports can overlap, so the answer to the earlier one, with the token from before
  # the list gained a name, can come last; it does not take the name away.
  test "an answer that brings the EE license held with fewer names keeps the one held" do
    _now = report("09-report-new-license")
    now = report("29-report-license-gains-feature")

    _now = report("09-report-new-license", now)

    assert Repo.get_by!(StoredLicense, jti: @ee_jti).features == ["required_second_factor"]
    assert {:ok, license} = Report.reporting(now)
    assert Queue.enabled?([license], "required_second_factor", now)
  end

  # D-266: what the answer writes, no person decided, so the governance plane records it.
  test "an answer that changes the licenses is recorded as the governance plane's decision, and one with nothing new is not" do
    _now = report("07-report-nothing-new")
    assert governance_decisions("license.receive") == []

    _now = report("09-report-new-license")
    _now = report("10-report-revoked-license")

    assert governance_decisions("license.receive") ==
             [%{"from" => "report"}, %{"from" => "report"}]
  end

  # D-251: an installation that does not know the state of an Enterprise request ignores it, and
  # keeps the licenses the same answer brings.
  test "an answer that carries an Enterprise request's state still puts its EE license in force" do
    now = report("22-report-enterprise-licensed")

    assert {:ok, %{edition: :ee, org: "Example Company Ltd"}} = Report.reporting(now)
    assert length(jtis()) == 2
  end

  # D-254: an EE license of the Enterprise key, marked online, holds only as it came with the
  # answer to a report from the license server its iss names, now and when a node loads it again.
  test "an EE license of the Enterprise key is kept only from the answer of the server its iss names" do
    example = FakeServer.example("22-report-enterprise-licensed")
    now = example["time"]

    answer = %{
      licenses: example["response"]["body"]["licenses"],
      revoked_licenses: [],
      revoked_keys: [],
      enterprise_request: nil
    }

    assert %{refused: 1} = Answer.keep(answer, "https://license.example", now, now)
    assert {:ok, %{edition: :ce}} = Report.reporting(now)

    assert %{refused: 0} = Answer.keep(answer, @server, now, now)
    assert {:ok, %{edition: :ee}} = Report.reporting(now)

    [ee] = Enum.filter(Store.licenses(), &(&1.edition == "ee"))
    assert ee.from_report

    # A row that says it came from no report's answer, as a file, is not held when loaded again.
    {2, _rows} = Repo.update_all(StoredLicense, set: [from_report: false])
    assert {:ok, %{edition: :ce}} = Report.reporting(now)

    # The same token in the next answer from that server marks the row as from it, so it holds.
    assert %{refused: 0} = Answer.keep(answer, @server, now, now)
    assert {:ok, %{edition: :ee}} = Report.reporting(now)
  end

  # D-251: the License page and `ehosctl license show` show the state each answer carries.
  test "each answer keeps the state of the Enterprise request it carries, and null clears it" do
    for {name, state, terms_agreed, license_by, license} <- [
          {"20-report-enterprise-waiting", :waiting, false, nil, nil},
          {"21-report-enterprise-accepted", :accepted, false, nil, nil},
          {"24-report-enterprise-terms-agreed", :accepted, true, 1_798_970_400, nil},
          {"22-report-enterprise-licensed", :licensed, true, 1_798_970_400,
           "d4b8f2c6-3e1a-4c7d-b9e5-0a2f1c3d4e33"}
        ] do
      _now = report(name)

      assert %{
               request_id: "c7f3e9a1-4b2d-4e8f-a6c5-9d1e0f2b3a01",
               state: ^state,
               asked_at: 1_797_933_600,
               terms_agreed: ^terms_agreed,
               decide_by: 1_798_106_400,
               license_by: ^license_by,
               license: ^license,
               reason: nil
             } = Store.enterprise_request(),
             name
    end

    # Each later answer to a later report: an answer to a report sent no later is left out.
    licensed = FakeServer.example("22-report-enterprise-licensed")["time"]
    _now = report("23-report-enterprise-closed", licensed + 1)

    assert %{state: :closed, license_by: nil, license: nil, reason: reason} =
             Store.enterprise_request()

    assert reason =~ "We could not confirm the legal name."

    _now = report("07-report-nothing-new", licensed + 2)
    assert %{request_id: nil, state: nil, reason: nil} = Store.enterprise_request()
  end

  # #2750: while a request waits for a decision or for its license, its state shows within 15
  # minutes, with no click.
  test "with an open request, the next report is due within 15 minutes, and after it the license's interval" do
    now = report("20-report-enterprise-waiting")
    assert Store.report().next_at == now + 15 * 60

    # The accepted request was asked more than 2 days before.
    now = report("21-report-enterprise-accepted")
    assert Store.report().next_at == now + 3600

    now = report("22-report-enterprise-licensed")
    assert Store.report().next_at == now + 7 * @day
  end

  test "2 days after its request, an open request is reported every hour" do
    asked_at =
      FakeServer.example("20-report-enterprise-waiting")["response"]["body"]["enterprise_request"][
        "asked_at"
      ]

    now = report("20-report-enterprise-waiting", asked_at + 2 * @day - 1)
    assert Store.report().next_at == now + 15 * 60

    now = report("20-report-enterprise-waiting", asked_at + 2 * @day)
    assert Store.report().next_at == now + 3600
  end

  test "the first report of an installation with an open request is due within 15 minutes" do
    sent = report("20-report-enterprise-waiting")
    :ok = Store.report_changed(next_at: nil)

    assert Report.run(@server, sent + 1) == :not_due
    assert Store.report().next_at in (sent + 2)..(sent + 1 + 15 * 60)
  end

  test "after the page to ask for Enterprise opens, the reports come every 15 minutes for an hour" do
    now = report("07-report-nothing-new")
    assert Store.report().next_at == now + 7 * @day

    :ok = Report.enterprise_page_opened(now + 60)
    assert Store.report().next_at == now + 60 + 15 * 60

    # No request yet: the next report keeps the short interval while the hour lasts.
    _now = report("07-report-nothing-new", now + 120)
    assert Store.report().next_at == now + 120 + 15 * 60

    _now = report("07-report-nothing-new", now + 60 + 3600)
    assert Store.report().next_at == now + 60 + 3600 + 7 * @day
  end

  test "an answer to a report sent before the one that set the Enterprise state leaves it" do
    sent = report("20-report-enterprise-waiting")
    nothing = %{licenses: [], revoked_licenses: [], revoked_keys: [], enterprise_request: nil}

    # Two reports overlap, as a scheduled one and "Check now" can: the older answer comes last.
    mock_report(fn _server, _body, _opts -> {:ok, nothing} end)
    assert Report.run(@server, sent - 10, force: true) == {:sent, :ok}
    assert %{state: :waiting} = Store.enterprise_request()

    mock_report(fn _server, _body, _opts -> {:ok, nothing} end)
    assert Report.run(@server, sent + 10, force: true) == {:sent, :ok}
    assert %{state: nil} = Store.enterprise_request()
  end

  test "an answer whose Enterprise request is out of bounds keeps the state held and the licenses" do
    _now = report("20-report-enterprise-waiting")
    example = FakeServer.example("22-report-enterprise-licensed")
    body = put_in(example["response"]["body"]["enterprise_request"]["state"], "paid")

    answer = fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(200, Jason.encode!(body["response"]["body"]))
    end

    assert Report.run(@server, example["time"], force: true, plug: answer) == {:sent, :ok}
    assert %{state: :waiting} = Store.enterprise_request()
    assert {:ok, %{edition: :ee}} = Report.reporting(example["time"])
  end

  test "an answer that revokes the EE license drops it and keeps its jti until its end" do
    _now = report("09-report-new-license")
    now = report("10-report-revoked-license")

    assert {:ok, %{jti: @ce_jti}} = Report.reporting(now)
    assert jtis() == [@ce_jti]
    assert MapSet.member?(Store.revocations().jtis, @ee_jti)
  end

  test "an answer that revokes the Community key keeps the CE license signed again by its recovery key" do
    _now = report("09-report-new-license")
    now = report("11-report-revoked-key")

    assert MapSet.member?(Store.revocations().kids, Examples.kid("community"))
    assert jtis() == Enum.sort([@ce_jti, @ee_jti])

    [ce] = Enum.filter(Store.licenses(), &(&1.jti == @ce_jti))

    assert ce.token |> JOSE.JWS.peek_protected() |> Jason.decode!() |> Map.fetch!("kid") ==
             Examples.kid("community_recovery")

    assert {:ok, %{jti: @ee_jti}} = Report.reporting(now)
  end

  test "an EE license signed by the CE key is refused, and the CE license stays in force" do
    now = report("16-report-wrong-edition-key")

    assert jtis() == [@ce_jti]
    assert {:ok, %{jti: @ce_jti, edition: :ce}} = Report.reporting(now)
  end

  test "a statement from the recovery key of the other edition revokes nothing" do
    now = report("17-report-wrong-edition-revocation")

    assert Store.revocations().kids == MapSet.new()
    assert {:ok, %{jti: @ee_jti}} = Report.reporting(now)
  end

  test "a refused report is recorded, tried again later, and leaves the license in force" do
    for {name, code} <- [
          {"12-report-refused-audience", "invalid_audience"},
          {"14-report-refused-stale", "stale_report"},
          {"15-report-refused-signature", "invalid_signature"}
        ] do
      :ok = Store.report_changed(failures: 0)
      server = FakeServer.start([name])
      now = FakeServer.example(name)["time"]

      assert Report.run(@server, now, force: true, plug: FakeServer.plug(server)) ==
               {:sent, {:refused, code}}

      [{"/api/v1/reports", body}] = FakeServer.requests(server)
      report = Store.report()
      assert {report.body, report.result, report.failures} == {body, code, 1}
      # Tried again after 5 minutes, and up to a quarter more.
      assert report.next_at in (now + 300)..(now + 375)
      assert {:ok, %{jti: @ce_jti}} = Report.reporting(now)
    end
  end

  test "a report that raises before it records waits longer each time, as a refused one does" do
    now = FakeServer.example("07-report-nothing-new")["time"]
    mock_report(fn _server, _body, _opts -> raise "the call raised" end)

    assert_raise RuntimeError, fn -> Report.run(@server, now, force: true) end
    assert Store.report().failures == 1
    assert Store.report().next_at in (now + 300)..(now + 375)

    mock_report(fn _server, _body, _opts -> raise "the call raised" end)
    later = now + 400

    assert_raise RuntimeError, fn -> Report.run(@server, later) end
    assert Store.report().failures == 2
    # 10 minutes, and up to a quarter more.
    assert Store.report().next_at in (later + 600)..(later + 750)
  end

  test "a report the server saw before is sent again once, with a new jti" do
    server = FakeServer.start(["13-report-refused-replay", "07-report-nothing-new"])
    now = FakeServer.example("07-report-nothing-new")["time"]

    assert Report.run(@server, now, force: true, plug: FakeServer.plug(server)) == {:sent, :ok}

    [{_path, first}, {_path2, second}] = FakeServer.requests(server)
    assert claims(first)["jti"] != claims(second)["jti"]
    assert Store.report().body == second
  end

  test "a report sent again is kept as sent when it was sent again, not when its answer came" do
    _now = report("20-report-enterprise-waiting")
    now = FakeServer.example("07-report-nothing-new")["time"]
    nothing = %{licenses: [], revoked_licenses: [], revoked_keys: [], enterprise_request: nil}

    mock_report(fn _server, _body, _opts -> {:error, {:refused, "replayed_report"}} end)

    # While the second report is in flight, the answer to a report sent later sets the request's
    # state as known from then, so the answer to the one sent first leaves it.
    mock_report(fn _server, _body, _opts ->
      :ok = Store.enterprise_state_changed(stored_state(), now)
      Process.sleep(1_100)
      {:ok, nothing}
    end)

    assert Report.run(@server, now, force: true) == {:sent, :ok}
    assert Store.report().sent_at == now
    assert %{state: :waiting} = Store.enterprise_request()
  end

  test "a refused connection leaves the license in force and fails at once" do
    {:ok, socket} = :gen_tcp.listen(0, [:binary, active: false])
    {:ok, port} = :inet.port(socket)
    :ok = :gen_tcp.close(socket)
    now = FakeServer.example("07-report-nothing-new")["time"]

    assert Report.run("https://127.0.0.1:#{port}", now, force: true, proxy: nil) ==
             {:sent, :unreachable}

    assert Store.report().result == "unreachable"
    assert {:ok, %{jti: @ce_jti}} = Report.reporting(now)
  end

  @tag timeout: 30_000
  test "a server that never answers leaves the license in force and fails within 10 seconds" do
    {:ok, socket} = :gen_tcp.listen(0, [:binary, active: false])
    {:ok, port} = :inet.port(socket)
    _acceptor = spawn_link(fn -> hold_open(socket) end)
    now = FakeServer.example("07-report-nothing-new")["time"]

    {elapsed_us, result} =
      :timer.tc(fn ->
        Report.run("https://127.0.0.1:#{port}", now, force: true, proxy: nil)
      end)

    assert result == {:sent, :timeout}
    assert elapsed_us < 11_000_000
    assert {:ok, %{jti: @ce_jti}} = Report.reporting(now)
  end

  test "two processes standing for two nodes send one report" do
    server = FakeServer.start(["07-report-nothing-new", "07-report-nothing-new"])
    now = FakeServer.example("07-report-nothing-new")["time"]
    :ok = Store.report_changed(next_at: now)

    results =
      1..2
      |> Enum.map(fn _node ->
        Task.async(fn -> Report.run(@server, now, plug: FakeServer.plug(server)) end)
      end)
      |> Task.await_many()

    assert Enum.sort(results) == Enum.sort([{:sent, :ok}, :not_due])
    assert length(FakeServer.requests(server)) == 1
  end

  test "the first report is scheduled at random within the license's period, and none is sent before" do
    now = FakeServer.example("07-report-nothing-new")["time"]

    assert Report.run(@server, now) == :not_due
    next_at = Store.report().next_at
    assert next_at in (now + 1)..(now + 7 * @day)
    assert Report.run(@server, next_at - 1) == :not_due
  end

  test "an unregistered installation sends no report" do
    :ok = Store.drop([@ce_jti])
    now = FakeServer.example("07-report-nothing-new")["time"]

    assert Report.run(@server, now, force: true) == :unregistered
    assert Store.report().body == nil
  end

  # Sends the report of the example `name`, at its time, and answers that time.
  defp report(name, now \\ nil) do
    server = FakeServer.start([name])
    now = now || FakeServer.example(name)["time"]
    assert Report.run(@server, now, force: true, plug: FakeServer.plug(server)) == {:sent, :ok}
    now
  end

  defp hold(tokens, now) do
    {:ok, _summary} =
      Repo.transact(fn ->
        :ok = Store.lock()
        {:ok, Answer.licenses(tokens, nil, now, true)}
      end)
  end

  defp mock_report(report), do: expect(ClientMock, :report, report)

  defp jtis, do: Store.licenses() |> Enum.map(& &1.jti) |> Enum.sort()

  defp built_as(digest, commit) do
    stub(Ehos.Version.SettingsMock, :image_digest, fn -> digest end)
    stub(Ehos.Version.SettingsMock, :commit, fn -> commit end)
  end

  defp claims(token), do: token |> JOSE.JWS.peek_payload() |> Jason.decode!()

  defp hold_open(socket) do
    {:ok, _connection} = :gen_tcp.accept(socket)
    Process.sleep(:infinity)
  end

  defp stored_state do
    stored = Store.enterprise_request()

    %{
      id: stored.request_id,
      state: stored.state,
      asked_at: stored.asked_at,
      terms_agreed: stored.terms_agreed,
      decide_by: stored.decide_by,
      license_by: stored.license_by,
      license: stored.license,
      reason: stored.reason
    }
  end
end
