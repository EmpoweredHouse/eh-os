defmodule Ehos.TelemetryFollowTest do
  # Following the logs as they come (D-97, #464): what the store is asked, the lines a subscriber
  # gets, and how a tail ends: its binding removed (FM-20), its hour over, its subscriber gone, its
  # store gone; and no more than three at once.
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LogStore

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Telemetry

  @moduletag evidence: "D-97"
  @moduletag :capture_log

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    application = Repo.get!(Ehos.Applications.Application, version.application_id)
    staging = environment_fixture()
    reader = person_fixture()

    binding =
      bind_role(
        reader,
        "ehos.application_administrator",
        {:application, application.id, staging.id}
      )

    # The implementation itself, at the address each test gives: a tail that stays open is a real
    # server's (Ehos.TailingStore).
    stub_log_store_over_http()
    # A store that is there has a second to begin its answer, wherever the run is slow.
    stub_timings(1_500, 100, 1_000)

    %{
      reader: Scope.for_person(reader),
      binding: binding,
      target: {application.name, staging.name},
      application: application
    }
  end

  defp store!(lines, opts \\ []), do: lines |> Ehos.TailingStore.start!(opts) |> stub_store_at()

  defp latest do
    Repo.one(
      from e in Event,
        where: e.action == "telemetry.read",
        order_by: [desc: e.occurred_at, desc: e.id],
        limit: 1
    )
  end

  test "sends the lines as they come, asked of the store's tail within the scope checked", c do
    store!([%{"_time" => "2026-10-13T10:00:00Z", "_msg" => "started", "_stream_id" => "x"}])

    assert {:ok, follower} =
             Telemetry.follow(c.reader, c.target, %{"grep" => "start", "since" => "7d"},
               start_offset: 30
             )

    assert_receive {:tail, "/select/logsql/tail", headers, form}, 2_000
    assert {"accountid", "1"} in headers
    assert form["query"] == ~s(*"start"*)
    assert form["start_offset"] == "30s"

    assert form["extra_stream_filters"] ==
             ~s({ehos.application="#{c.application.name}",ehos.environment="#{elem(c.target, 1)}"})

    assert_receive {Telemetry, ^follower, {:lines, [%{"_msg" => "started"} = line]}}, 2_000
    refute Map.has_key?(line, "_stream_id")

    # One record for the whole tail.
    assert %{outcome: :allowed, details: %{"follow" => true, "grep" => "start"}} = latest()

    :ok = Ehos.Followers.let_go(c.reader.person.id)
  end

  # #1366: the store reads and cancels its own tail, so a mock of the store stands in for all of it.
  test "reads its tail's messages through the store, and cancels the tail when let go of", c do
    tail = Req.Response.new()
    mock_tail(tail)
    mock_read_tail(tail)
    mock_cancel_tail(tail)

    {:ok, follower} = Telemetry.follow(c.reader, c.target, %{})
    ref = Process.monitor(follower)

    send(follower, {:store_says, ~s({"_msg":"started"}\n)})
    send(follower, :not_the_tails)
    assert_receive {Telemetry, ^follower, {:lines, [%{"_msg" => "started"}]}}, 2_000

    :ok = Telemetry.unfollow(follower)
    assert_receive {:cancelled, ^tail}, 2_000
    assert_receive {:DOWN, ^ref, :process, ^follower, :normal}, 2_000
  end

  test "ends once the binding that let it read is removed, and records the refusal (FM-20)", c do
    store!([])
    {:ok, follower} = Telemetry.follow(c.reader, c.target, %{})
    assert_receive {:tail, _path, _headers, _form}, 2_000

    Repo.delete!(%RoleBinding{id: c.binding.id})

    assert_receive {Telemetry, ^follower, {:end, :refused}}, 2_000

    assert %{outcome: :refused, reason: "missing_capability", details: %{"follow" => true}} =
             latest()
  end

  @tag evidence: "D-102"
  test "of EHOS's own logs, by the platform operator, ends once that binding is removed", _c do
    operator = person_fixture()
    binding = bind_role(operator, "ehos.platform_operator")
    operator = Scope.for_person(operator)

    store!([])
    {:ok, follower} = Telemetry.follow(operator, :platform, %{})
    assert_receive {:tail, _path, headers, _form}, 2_000
    assert {"accountid", "2"} in headers

    Repo.delete!(%RoleBinding{id: binding.id})

    assert_receive {Telemetry, ^follower, {:end, :refused}}, 2_000
    assert %{outcome: :refused, capability: "ehos.platform_telemetry.read"} = latest()

    assert Repo.exists?(
             from e in Event,
               where:
                 e.action == "telemetry.read" and e.outcome == :allowed and
                   e.capability == "ehos.platform_telemetry.read"
           )
  end

  test "ends sooner when what opened it ends sooner", c do
    store!([])

    stub_timings(10_000, 100, 1_000)

    {:ok, follower} =
      Telemetry.follow(c.reader, c.target, %{}, ends_at: System.os_time(:second) + 1)

    assert_receive {Telemetry, ^follower, {:end, :credential_expired}}, 3_000
  end

  test "sends no line once what opened it has ended, whatever comes first", c do
    store!([%{"_time" => "2026-10-13T10:00:00Z", "_msg" => "too late"}])
    {:ok, follower} = Telemetry.follow(c.reader, c.target, %{}, ends_at: System.os_time(:second))

    assert_receive {Telemetry, ^follower, {:end, :credential_expired}}, 4_000
    refute_received {Telemetry, ^follower, {:lines, _lines}}
  end

  test "ends when its time is over", c do
    store!([])
    {:ok, follower} = Telemetry.follow(c.reader, c.target, %{})
    assert_receive {Telemetry, ^follower, {:end, :expired}}, 4_000
  end

  test "lets go of the store when its subscriber goes", c do
    store!([])
    subscriber = spawn(fn -> Process.sleep(:infinity) end)
    {:ok, follower} = Telemetry.follow(c.reader, c.target, %{}, subscriber: subscriber)
    ref = Process.monitor(follower)

    Process.exit(subscriber, :kill)
    assert_receive {:DOWN, ^ref, :process, ^follower, :normal}, 2_000
  end

  test "stops between its callbacks when let go of, its record written", c do
    store!([])
    subscriber = spawn(fn -> Process.sleep(:infinity) end)
    {:ok, follower} = Telemetry.follow(c.reader, c.target, %{}, subscriber: subscriber)
    ref = Process.monitor(follower)

    # At once, while it may still be asking the store: it finishes that first, never killed in it.
    :ok = Telemetry.unfollow(follower)

    assert_receive {:DOWN, ^ref, :process, ^follower, :normal}, 2_000
    assert Repo.exists?(from e in Event, where: e.action == "telemetry.read")
  end

  test "ends when the store goes, or never answers", c do
    stub_store_at("http://127.0.0.1:1")

    {:ok, follower} = Telemetry.follow(c.reader, c.target, %{})
    assert_receive {Telemetry, ^follower, {:end, :unavailable}}, 3_000
  end

  test "goes when the store never begins its answer, and its subscriber can tell", c do
    stub_timings(1_500, 100, 300)
    store!([], stall: true, hold: 1_500)
    {:ok, follower} = Telemetry.follow(c.reader, c.target, %{})
    ref = Process.monitor(follower)

    assert_receive {:DOWN, ^ref, :process, ^follower, :killed}, 2_000
    # And it no longer counts: the person may follow again. The Registry lets go of it soon after.
    assert_eventually(fn ->
      Registry.count_match(Ehos.Telemetry.Followers, c.reader.person.id, :_) == 0
    end)
  end

  test "is recorded refused, and never allowed, when the store will not answer", c do
    stub_store_at("http://127.0.0.1:1")

    {:ok, follower} = Telemetry.follow(c.reader, c.target, %{})
    assert_receive {Telemetry, ^follower, {:end, :unavailable}}, 3_000

    assert [%{outcome: :refused, reason: "unavailable"}] =
             Repo.all(from e in Event, where: e.action == "telemetry.read")
  end

  test "are three at most for one principal, even asked for all at once", c do
    store!([])
    test = self()

    results =
      1..6
      |> Enum.map(fn _tail ->
        Task.async(fn -> Telemetry.follow(c.reader, c.target, %{}, subscriber: test) end)
      end)
      |> Task.await_many()

    assert Enum.count(results, &match?({:ok, _follower}, &1)) == 3
    assert Enum.count(results, &(&1 == {:error, :too_many_tails})) == 3

    :ok = Ehos.Followers.let_go(c.reader.person.id)
  end

  test "are three at most for one principal", c do
    store!([])

    for _tail <- 1..3, do: assert({:ok, _follower} = Telemetry.follow(c.reader, c.target, %{}))

    assert Telemetry.follow(c.reader, c.target, %{}) == {:error, :too_many_tails}

    # The three record themselves as their store answers, in their own time: the refusal is found
    # by its reason.
    assert Repo.exists?(
             from e in Event,
               where: e.action == "telemetry.read" and e.reason == "too_many_tails"
           )

    :ok = Ehos.Followers.let_go(c.reader.person.id)
  end

  test "are refused, and recorded, where reading is", c do
    outsider = Scope.for_person(person_fixture())
    assert Telemetry.follow(outsider, c.target, %{}) == {:error, :forbidden}
    assert %{outcome: :refused, reason: "missing_capability"} = latest()
  end

  defp assert_eventually(check, tries \\ 50) do
    cond do
      check.() -> :ok
      tries == 0 -> flunk("it did not happen")
      true -> Process.sleep(20) && assert_eventually(check, tries - 1)
    end
  end

  defp mock_tail(tail) do
    Hammox.stub(Ehos.Telemetry.StoreMock, :tail, fn _tenant, _stream, _logsql, _start_offset ->
      {:ok, tail}
    end)
  end

  # The test's messages stand for the store's: one carries a line, any other is not the tail's.
  defp mock_read_tail(tail) do
    Hammox.stub(Ehos.Telemetry.StoreMock, :read_tail, fn
      ^tail, {:store_says, data} -> {:ok, [data: data]}
      ^tail, _other -> :unknown
    end)
  end

  defp mock_cancel_tail(tail) do
    test = self()

    Hammox.stub(Ehos.Telemetry.StoreMock, :cancel_tail, fn ^tail ->
      send(test, {:cancelled, tail})
      :ok
    end)
  end
end
