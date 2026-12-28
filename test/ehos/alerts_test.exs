defmodule Ehos.AlertsTest do
  # D-263 (#2840): the platform's administrators are told of a restart of the governance plane
  # outside an upgrade, and of callers refused in number; at most one mail of each kind in an hour,
  # and a line in the log each time. The watch is asked for its passes, at a time the test sets.
  use Ehos.DataCase, async: true

  import Ecto.Query, only: [from: 2]
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.MigrationsFixtures
  import ExUnit.CaptureLog
  import Hammox

  alias Ecto.Adapters.SQL.Sandbox
  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Alerts
  alias Ehos.Alerts.{Alive, Notice, Refusals, Server, Servers, Watch}
  alias Ehos.Mailer.{DeliveryMock, SettingsMock}
  alias Ehos.Telemetry.StoreMock

  doctest Refusals

  @moduletag evidence: "D-263"

  @start ~U[2027-01-10 12:00:30.000000Z]
  @relay_down {:error, {:retries_exceeded, "the relay does not answer"}}

  setup :verify_on_exit!

  setup do
    at(@start)
    no_refusals_stored()
    table = :"refusals_#{System.unique_integer([:positive])}"
    start_supervised!({Refusals, name: table})

    admin = person_fixture()
    bind_role(admin, "ehos.administrator")
    %{admin: admin, table: table}
  end

  describe "a server that" do
    test "ended in the same pod is told once, to each administrator who can be told", c do
      other = person_fixture()
      bind_role(other, "ehos.administrator")
      not_told(c.admin)

      ran("gov-a", from: -600, to: -240)
      server("gov-a", -60)

      log = capture_log(fn -> pass("gov-a", c.table) end)
      assert log =~ "stopped outside an upgrade at about 2027-01-10 11:56 UTC, in the pod gov-a"

      mails = mails()
      assert recipients(mails) == Enum.sort([c.admin.email, other.email])

      assert [%{subject: "EHOS stopped and started again in " <> _name, text_body: text} | _] =
               mails

      assert text =~
               "It stopped at about 11:56 UTC on 10 January 2027, and answered again at about " <>
                 "11:59 UTC on 10 January 2027."

      assert text =~ "kubectl -n ehos-system describe pod gov-a"
      assert text =~ "/installation/logs"
      assert routed?("/installation/logs", EhosWeb.PlatformLogsLive)

      refute told?(fn -> pass("gov-a", c.table) end)
      assert mails() == []
    end

    test "was asked to stop, and started again in the same pod, is told", c do
      ran("gov-a", from: -600, to: -240, stopped: -230)
      server("gov-a", -60)

      assert capture_log(fn -> pass("gov-a", c.table) end) =~ "in the pod gov-a"
      assert length(mails()) == 1
    end

    test "vanished with its pod is told, once it was not alive for 3 minutes", c do
      ran("gov-a", from: -6_000, to: -170)
      server("gov-b", -900)

      refute told?(fn -> pass("gov-b", c.table) end)

      at(after_start(30))
      alive("gov-b", -900)
      assert capture_log(fn -> pass("gov-b", c.table) end) =~ "in the pod gov-a"

      # The other server ran all the time, so nothing says the console was away.
      assert [%{text_body: text}] = mails()
      assert text =~ "Another server was running."
    end

    test "an upgrade replaced is not told: its pod is another, and it was asked to stop", c do
      ran("gov-a", from: -6_000, to: -600, stopped: -590)
      server("gov-b", -650)

      refute told?(fn -> pass("gov-b", c.table) end)
      assert mails() == []
    end

    test "is alive is not told", c do
      ran("gov-a", from: -6_000, to: -100)
      server("gov-b", -5_000)

      refute told?(fn -> pass("gov-b", c.table) end)
      assert mails() == []
    end

    # Every row looks old after a database that did not answer; the others write theirs first.
    test "wrote nothing while the database was away is not told by one that just wrote again",
         c do
      ran("gov-a", from: -6_000, to: -600)
      ran("gov-b", from: -6_000, to: -600)
      # Before its own first write too.
      refute told?(fn -> pass("gov-b", c.table) end)
      alive("gov-b", -6_000)
      refute told?(fn -> pass("gov-b", c.table) end)

      for seconds <- [60, 120, 180] do
        at(after_start(seconds))
        for pod <- ["gov-a", "gov-b"], do: alive(pod, -6_000)
        refute told?(fn -> pass("gov-b", c.table) end)
      end

      assert mails() == []
    end

    test "ended twice within the hour is told in the first mail and in one an hour later", c do
      ran("gov-a", from: -600, to: -240)
      server("gov-a", -60)
      capture_log(fn -> pass("gov-a", c.table) end)
      assert length(mails()) == 1

      # It ends again after 10 minutes, and a third time after 20.
      alive("gov-a", -60, at: 600)
      at(after_start(700))
      server("gov-a", 660)
      assert capture_log(fn -> pass("gov-a", c.table) end) =~ "in the pod gov-a"
      alive("gov-a", 660, at: 1_200)
      at(after_start(1_300))
      server("gov-a", 1_260)
      assert capture_log(fn -> pass("gov-a", c.table) end) =~ "in the pod gov-a"
      assert mails() == []

      at(after_start(3_599))
      pass("gov-a", c.table)
      assert mails() == []

      at(after_start(3_600))
      pass("gov-a", c.table)
      assert [%{text_body: text}] = mails()
      assert text |> String.split("It stopped at about") |> length() == 3
    end

    test "ended is told again each minute until the relay takes the message", c do
      ran("gov-a", from: -600, to: -240)
      server("gov-a", -60)
      expect(DeliveryMock, :deliver, fn _email -> @relay_down end)
      capture_log(fn -> pass("gov-a", c.table) end)

      stub_with(DeliveryMock, Ehos.Mailer.DeliveryImpl)
      at(after_start(60))
      pass("gov-a", c.table)
      assert length(mails()) == 1
    end

    test "ended is a line in the log alone where the installation sends no mail", c do
      stub(SettingsMock, :enabled?, fn -> false end)
      ran("gov-a", from: -600, to: -240)
      server("gov-a", -60)

      assert capture_log(fn -> pass("gov-a", c.table) end) =~ "in the pod gov-a"

      # Mail turned on later tells of nothing old.
      stub(SettingsMock, :enabled?, fn -> true end)
      pass("gov-a", c.table)
      assert mails() == []
    end
  end

  test "a writer that crashed goes on with the row of its server, and nothing is told", c do
    [_refusals, {Alive, opts}, {Watch, [server: id]}] = Alerts.children("gov-a", true)
    opts = [name: :"alive_#{id}", interval: :timer.hours(1)] ++ opts

    for _start <- 1..2 do
      # Its first write, before the test's database is its own, fails and is logged.
      assert capture_log(fn ->
               alive = start_supervised!({Alive, opts})
               :sys.get_state(alive)
             end) =~ "EHOS did not write that it is alive"

      alive = GenServer.whereis(opts[:name])
      Sandbox.allow(Ehos.Repo, self(), alive)
      Hammox.allow(Ehos.ClockMock, self(), alive)
      send(alive, :alive)
      :sys.get_state(alive)
      stop_supervised!(Alive)
    end

    assert [%Server{id: ^id, pod: "gov-a"}] = Ehos.Repo.all(Server)
    refute told?(fn -> pass("gov-a", c.table) end)
  end

  test "a server asked to stop writes it in its own row, not in an earlier one of its pod" do
    ran("gov-a", from: -600, to: -240)
    server("gov-a", -60)

    assert Alerts.stopping("gov-a") == :ok

    assert [%Server{stopped_at: nil}, %Server{stopped_at: @start}] =
             Enum.sort_by(Ehos.Repo.all(Server), & &1.started_at, DateTime)
  end

  test "a server of a week ago is forgotten", c do
    ran("gov-old", from: -9 * 86_400, to: -8 * 86_400, stopped: -8 * 86_400)
    server("gov-a", -60)
    pass("gov-a", c.table)

    assert [%Server{pod: "gov-a"}] = Ehos.Repo.all(Server)
  end

  describe "refusals" do
    test "past 1,000 in 5 minutes are told, with the address that has the most", c do
      server("gov-a", -60)
      refuse(c.table, "203.0.113.7", 700, at: -120)
      refuse(c.table, "198.51.100.1", 299, at: -240)

      refute told?(fn -> pass("gov-a", c.table) end)
      assert mails() == []

      refuse(c.table, "198.51.100.1", 1, at: -180)

      assert capture_log(fn -> pass("gov-a", c.table) end) =~
               "EHOS refused 1000 connections and requests since 2027-01-10 11:00 UTC"

      assert [%{subject: "EHOS refused 1000 connections and requests in " <> _, text_body: text}] =
               mails()

      assert text =~ "The address 203.0.113.7 has the most of them: 700."
      assert text =~ "/installation/logs/security"
      assert routed?("/installation/logs/security", EhosWeb.SecurityLogsLive)

      # Told once.
      at(after_start(60))
      refute told?(fn -> pass("gov-a", c.table) end)
      assert mails() == []
    end

    test "of the ingress controller are added, and the bound of all addresses is named", c do
      server("gov-a", -60)
      refuse(c.table, "203.0.113.7", 400, at: -120)
      stored(%{-120 => 600}, {"127.0.0.1", 500})

      assert capture_log(fn -> pass("gov-a", c.table) end) =~ "EHOS refused 1000 connections"
      assert [%{text_body: text}] = mails()
      assert text =~ "All addresses together reached the limit of open connections, 500 times."
    end

    test "that go on are told in one mail an hour, with everything since the last", c do
      server("gov-a", -60)
      refuse(c.table, "203.0.113.7", 1_000, at: -120)
      capture_log(fn -> pass("gov-a", c.table) end)
      assert length(mails()) == 1

      refuse(c.table, "203.0.113.7", 3_000, at: 600)
      at(after_start(720))
      assert capture_log(fn -> pass("gov-a", c.table) end) =~ "EHOS refused 3000"
      assert mails() == []

      at(after_start(3_600))
      pass("gov-a", c.table)
      assert [%{subject: "EHOS refused 3000 " <> _more}] = mails()
    end

    test "of an address past a limit without an account are counted" do
      # The node's own table, which other tests add to: an address of this test alone.
      <<a, b, c>> = :crypto.strong_rand_bytes(3)
      address = "10.#{a}.#{b}.#{c}"
      stub(EhosWeb.SettingsMock, :client_addresses?, fn -> true end)
      stub(EhosWeb.SettingsMock, :uncounted_addresses, fn -> [] end)
      stub(Ehos.RateLimitMock, :hit, fn _key, _window, _limit, _increment -> {:deny, 1_000} end)

      conn = %{Plug.Test.conn(:get, "/") | remote_ip: {10, a, b, c}}
      assert EhosWeb.AnonymousCalls.count(conn, :keys, :api).status == 429

      now = Refusals.minute(DateTime.utc_now())
      assert [1] = for({{_at, ^address}, n} <- Refusals.counts(now - 1, now + 1), do: n)
    end
  end

  test "while an upgrade rolls out past this release, the newer one tells", c do
    ran("gov-a", from: -600, to: -240)
    server("gov-a", -60)
    apply_unknown_migration()

    refute told?(fn -> pass("gov-a", c.table) end)
    assert mails() == []
  end

  test "of two servers, one logs and one mails" do
    seen = Notice.get(:refusals)
    assert Notice.log?(seen, @start)
    refute Notice.log?(seen, @start)

    assert Notice.claim?(:refusals, @start)
    refute Notice.claim?(:refusals, @start)
    # One that stopped while it mailed holds the others back for 10 minutes.
    refute Notice.claim?(:refusals, after_start(599))
    assert Notice.claim?(:refusals, after_start(600))
  end

  ## Helpers

  # Whether an alert is in the log, which other tests write to meanwhile.
  defp told?(pass), do: capture_log(pass) =~ ~r/stopped outside an upgrade|EHOS refused/

  # As the newest server of `pod`.
  defp pass(pod, table) do
    newest = from s in Server, where: s.pod == ^pod, order_by: [desc: s.started_at], limit: 1
    :ok = Watch.pass(Ehos.Repo.one!(newest).id, table)
  end

  defp at(time), do: stub(Ehos.ClockMock, :utc_now, fn -> time end)
  defp after_start(seconds), do: DateTime.add(@start, seconds)

  # A server that ran from one time to another, in seconds from the start, and whether it was asked
  # to stop.
  defp ran(pod, times) do
    Ehos.Repo.insert!(%Server{
      id: Ecto.UUID.generate(),
      pod: pod,
      started_at: after_start(times[:from]),
      alive_since: after_start(times[:from]),
      alive_at: after_start(times[:to]),
      stopped_at: times[:stopped] && after_start(times[:stopped])
    })
  end

  # The server that runs now, started then and alive without a gap since.
  defp server(pod, started) do
    now = Ehos.Clock.current().utc_now()

    Ehos.Repo.insert!(%Server{
      id: Ecto.UUID.generate(),
      pod: pod,
      started_at: after_start(started),
      alive_since: after_start(started),
      alive_at: now
    })
  end

  # The minute's write of the server of `pod` that started then.
  defp alive(pod, started, opts \\ []) do
    server = Ehos.Repo.get_by!(Server, pod: pod, started_at: after_start(started))
    now = if opts[:at], do: after_start(opts[:at]), else: Ehos.Clock.current().utc_now()
    :ok = Servers.alive(Map.take(server, [:id, :pod, :started_at]), now)
  end

  defp refuse(table, address, times, at: seconds) do
    key = {Refusals.minute(after_start(seconds)), address}
    :ets.update_counter(table, key, times, {key, 0})
  end

  defp no_refusals_stored,
    do: stub(StoreMock, :query, fn _tenant, _stream, _logsql -> {:ok, [], :whole} end)

  # What the store answers for each count that the watch asks.
  defp stored(by_minute, {address, count}) do
    minutes =
      for {seconds, refused} <- by_minute do
        time = %{after_start(seconds) | second: 0, microsecond: {0, 0}}
        %{"_time" => DateTime.to_iso8601(time), "refused" => "#{refused}"}
      end

    stub(StoreMock, :query, fn :security, %{"ehos.source" => "security"}, logsql ->
      if logsql =~ "stats by (_time:1m)",
        do: {:ok, minutes, :whole},
        else: {:ok, [%{"address" => address, "refused" => "#{count}"}], :whole}
    end)
  end

  # People an alert does not reach: disabled, invited alone, or an administrator past their end.
  defp not_told(admin) do
    disabled = person_fixture()
    bind_role(disabled, "ehos.administrator")
    {:ok, _disabled} = Accounts.disable_person(Scope.for_person(admin), disabled)
    invited = unconfirmed_person_fixture()
    bind_role(invited, "ehos.administrator")
    _operator = bind_role(person_fixture(), "ehos.platform_operator")
  end

  defp routed?(path, live),
    do:
      match?(
        %{phoenix_live_view: {^live, _action, _opts, _session}},
        Phoenix.Router.route_info(EhosWeb.Router, "GET", path, "")
      )

  defp recipients(mails),
    do: mails |> Enum.map(fn %{to: [{_, email}]} -> email end) |> Enum.sort()

  defp mails do
    receive do
      {:email, %Swoosh.Email{} = email} -> [email | mails()]
    after
      0 -> []
    end
  end
end
