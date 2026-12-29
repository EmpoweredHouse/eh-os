defmodule Ehos.AlertsTest do
  # D-263 (#2840): the platform's administrators are told of a restart of the governance plane
  # outside an upgrade, and of callers refused in number; at most one mail of each kind in an hour,
  # and a line in the log each time. The watch is asked for its passes, at a time the test sets.
  use Ehos.DataCase, async: true, group: :office_application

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
  alias Ehos.Alerts.{Alive, Notice, Refusals, RoleChangesNotice, Server, Servers, Watch}
  alias Ehos.Audit.Event
  alias Ehos.Mailer.{DeliveryImpl, DeliveryMock, SettingsMock}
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

      stub_with(DeliveryMock, DeliveryImpl)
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
    [_refusals, {Alive, opts}, {Watch, [server: id]}] =
      Alerts.children(Alerts.server("gov-a"), true)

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

    own = "gov-a" |> server(-60) |> Map.take([:id, :pod, :started_at])
    assert Alerts.stopping(own) == :ok

    assert [%Server{stopped_at: nil}, %Server{stopped_at: @start}] =
             Enum.sort_by(Ehos.Repo.all(Server), & &1.started_at, DateTime)
  end

  test "a server asked to stop before its first write is not told, though it writes after", c do
    own = %{Alerts.server("gov-a") | started_at: after_start(-30)}
    assert Alerts.stopping(own) == :ok
    :ok = Servers.alive(own, @start)

    server("gov-b", -20)
    for seconds <- [60, 120, 180, 240], do: alive("gov-b", -20, at: seconds)
    at(after_start(240))
    refute told?(fn -> pass("gov-b", c.table) end)
  end

  test "an end found while the mail of the one before it was sent stays to be told" do
    ran("gov-a", from: -600, to: -240)
    own = server("gov-a", -60)
    [told] = Servers.ended(own, @start, told?: false)

    alive("gov-a", -600, at: 60)
    later = server("gov-a", 120)

    anew =
      later |> Servers.ended(after_start(180), told?: false) |> Enum.find(&(&1.id == told.id))

    # The same server can find both ends.
    :ok = Servers.told([%{told | back_at: anew.back_at}], after_start(200))

    :ok = Servers.told([told], after_start(200))
    assert told.id in Enum.map(Servers.untold(), & &1.id)
    :ok = Servers.told([anew], after_start(200))
    refute told.id in Enum.map(Servers.untold(), & &1.id)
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
               "EHOS refused at least 1000 connections and requests since 2027-01-10 10:55 UTC"

      assert [%{subject: "EHOS refused 1000 connections and requests in " <> _, text_body: text}] =
               mails()

      assert text =~ "EHOS counted the most for the address 203.0.113.7, at least 700."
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

      assert capture_log(fn -> pass("gov-a", c.table) end) =~
               "EHOS refused at least 1000 connections"

      assert [%{text_body: text}] = mails()
      assert text =~ "All addresses together reached the limit of open connections, 500 times."
    end

    test "are counted for the last 5 minutes when the store cannot count an hour of them", c do
      server("gov-a", -60)

      stub(StoreMock, :query, fn _tenant, _stream, logsql ->
        if logsql =~ "[2027-01-10T11:55:00Z" and logsql =~ "stats by (_time:1m)",
          do: {:ok, [%{"_time" => "2027-01-10T11:58:00Z", "refused" => "9000"}], :whole},
          else: {:error, :unavailable}
      end)

      refuse(c.table, "203.0.113.7", 2, at: -120)

      assert capture_log(fn -> pass("gov-a", c.table) end) =~ "EHOS refused at least 9002"

      # The store does not say whom, so the mail names nobody to block.
      assert [%{text_body: text}] = mails()
      assert text =~ "EHOS refused at least 9002"
      refute text =~ "203.0.113.7"
    end

    test "name no address when this node did not count each, but the bound of all may be", c do
      server("gov-a", -60)
      minute = Refusals.minute(after_start(-120))
      :ets.insert(c.table, [{{minute, :all}, 20_000}, {{minute, :uncounted}, 9_000}])
      stored(%{-120 => 3}, {"203.0.113.7", 3})
      capture_log(fn -> pass("gov-a", c.table) end)
      assert [%{text_body: text}] = mails()
      assert text =~ "at least 20003"
      refute text =~ "203.0.113.7"

      :ets.insert(c.table, [{{minute + 60, :all}, 20_000}, {{minute + 60, :uncounted}, 9_000}])
      at(after_start(3_600))
      stored(%{3_480 => 3}, {"127.0.0.1", 3})
      capture_log(fn -> pass("gov-a", c.table) end)
      assert [%{text_body: text}] = mails()
      assert text =~ "All addresses together reached the limit"
    end

    test "right after a mail are in the next one, though it comes some minutes late", c do
      server("gov-a", -60)
      refuse(c.table, "203.0.113.7", 1_000, at: -120)
      capture_log(fn -> pass("gov-a", c.table) end)
      assert length(mails()) == 1

      refuse(c.table, "203.0.113.7", 5_000, at: 30)
      at(after_start(3_780))
      capture_log(fn -> pass("gov-a", c.table) end)
      assert [%{subject: "EHOS refused 5000 " <> _more}] = mails()
    end

    test "that go on are told in one mail an hour, with everything since the last", c do
      server("gov-a", -60)
      refuse(c.table, "203.0.113.7", 1_000, at: -120)
      capture_log(fn -> pass("gov-a", c.table) end)
      assert length(mails()) == 1

      refuse(c.table, "203.0.113.7", 3_000, at: 600)
      at(after_start(720))
      assert capture_log(fn -> pass("gov-a", c.table) end) =~ "EHOS refused at least 3000"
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

      assert [[1]] = :ets.match(Refusals, {{:_, address}, :"$1"})
    end
  end

  describe "role changes through an application (D-267)" do
    @describetag evidence: "D-267"

    setup c do
      grace = person_fixture()
      version = submit_manifest!(c.admin, manifest_fixture())
      environment = environment_fixture(%{name: "live"})
      place = %{application_id: version.application_id, environment_id: environment.id}
      server("gov-a", -60)
      %{grace: grace, place: place}
    end

    test "are told from 30 on, with the application and never the people, once an hour", c do
      change(c, 29, at: -120)
      # A role bound before is no change, and one from before the two hours is not counted.
      change(c, 5, at: -120, action: "role_binding.grant", details: %{"bound" => "before"})
      change(c, 30, at: -7_501)
      refute role_changes_told?(c)
      assert mails() == []

      other = person_fixture()

      change(%{c | grace: other}, 1,
        at: -60,
        action: "role_binding.grant",
        details: %{"bound" => "now"}
      )

      assert capture_log(fn -> pass("gov-a", c.table) end) =~
               "People changed 30 roles through the application office in the environment live"

      assert [%{subject: "Many roles changed through an application in " <> _, text_body: text}] =
               mails()

      assert text =~
               "Application office, environment live: 30 role changes, in the name of 2 people, since "

      assert text =~ "/installation/audit"
      assert routed?("/installation/audit", EhosWeb.AuditLive)
      refute text =~ c.grace.email

      at(after_start(60))
      refute role_changes_told?(c)
      assert mails() == []

      # One more is no news, also when the ones told of are too old to be counted; 30 more are.
      change(c, 1, at: 90)

      for seconds <- [3_600, 7_440] do
        at(after_start(seconds))
        refute role_changes_told?(c)
        assert mails() == []
      end

      change(c, 29, at: 7_450)
      at(after_start(7_500))
      assert role_changes_told?(c)
      assert [%{text_body: text}] = mails()

      assert text =~
               "30 role changes, in the name of 1 person, since 12:00 UTC on 10 January 2027."
    end

    test "are told again after 30 more, whenever another application's were told", c do
      other = %{c | place: %{c.place | environment_id: environment_fixture(%{name: "other"}).id}}
      change(c, 30, at: -60)
      assert role_changes_told?(c)
      assert [_mail] = mails()

      change(c, 15, at: 30)
      change(other, 30, at: 30)
      at(after_start(60))
      assert capture_log(fn -> pass("gov-a", c.table) end) =~ "in the environment other"
      assert mails() == []

      change(c, 15, at: 90)
      at(after_start(120))
      log = capture_log(fn -> pass("gov-a", c.table) end)
      assert log =~ "changed 30 roles through the application office in the environment live"
      refute log =~ "in the environment other"

      at(after_start(3_600))
      pass("gov-a", c.table)
      assert [%{text_body: text}] = mails()
      assert text =~ "environment live: 30 role changes"
      assert text =~ "environment other: 30 role changes"
    end

    test "wait for the next mail when the relay is down, and one of two servers logs them", c do
      change(c, 30, at: -60)
      stub(DeliveryMock, :deliver, fn _email -> @relay_down end)
      assert role_changes_told?(c)

      stub_with(DeliveryMock, DeliveryImpl)
      at(after_start(60))
      refute role_changes_told?(c)
      assert [%{text_body: text}] = mails()
      assert text =~ "30 role changes"

      place = {Ecto.UUID.generate(), Ecto.UUID.generate()}
      assert RoleChangesNotice.log?(place, nil, @start)
      refute RoleChangesNotice.log?(place, nil, @start)
      assert RoleChangesNotice.log?(place, @start, after_start(60))
      refute RoleChangesNotice.log?(place, @start, after_start(60))
    end

    test "keep the time of the latest mail when the relay accepts an earlier one after it" do
      place = {Ecto.UUID.generate(), Ecto.UUID.generate()}
      :ok = RoleChangesNotice.mailed([place], after_start(600))
      :ok = RoleChangesNotice.mailed([place], @start)
      assert RoleChangesNotice.all()[place].mailed_at == after_start(600)

      :ok = RoleChangesNotice.mailed([place], after_start(3_600))
      assert RoleChangesNotice.all()[place].mailed_at == after_start(3_600)
    end

    test "of one application are told though another's were told between them", c do
      other = %{c | place: %{c.place | environment_id: environment_fixture(%{name: "other"}).id}}
      change(other, 29, at: -120)
      change(c, 30, at: -120)
      assert capture_log(fn -> pass("gov-a", c.table) end) =~ "in the environment live"
      assert [%{text_body: text}] = mails()
      refute text =~ "environment other"

      change(other, 29, at: 30)
      at(after_start(60))
      assert capture_log(fn -> pass("gov-a", c.table) end) =~ "in the environment other"
      assert mails() == []

      at(after_start(3_600))
      pass("gov-a", c.table)
      assert [%{text_body: text}] = mails()
      assert text =~ "environment other: 58 role changes"
      refute text =~ "environment live"
    end

    test "are told when a person reached the limit of a day, however few came lately", c do
      change(c, 1, at: -60, outcome: :refused, reason: "beyond_rule")
      refute role_changes_told?(c)

      change(c, 1, at: -60, outcome: :refused, reason: "too_many_role_changes")
      assert capture_log(fn -> pass("gov-a", c.table) end) =~ "one reached the limit of 24 hours"
      assert [%{text_body: text}] = mails()

      assert text =~
               "environment live: A person reached the limit of role changes in 24 hours, and EHOS " <>
                 "refuses their next changes there."
    end
  end

  test "a caller with many addresses fills no memory: past 10,000 rows only the minute counts",
       c do
    for n <- 1..10_050, do: Refusals.count("2001:db8:#{Integer.to_string(n, 16)}::", c.table)

    now = Refusals.minute(DateTime.utc_now())
    assert :ets.info(c.table, :size) <= 10_002
    by_minute = Refusals.by_minute(now - 2, now + 1, c.table)
    assert by_minute |> Map.values() |> Enum.sum() == 10_050
    # The one with the most may be one that is not in the table.
    assert Refusals.most(now - 2, now + 1, c.table) == :uncounted

    # Not once the table has room again either: the addresses of that minute were not all counted.
    :ets.match_delete(c.table, {{:_, :"$1"}, 1})
    Refusals.count("203.0.113.7", c.table)
    assert :ets.info(c.table, :size) < 10
    assert Refusals.most(now - 2, now + 1, c.table) == :uncounted
  end

  test "the address with the most is an IPv6 one's /64", c do
    for _refusal <- 1..2, do: Refusals.count("2001:db8:1:2::", c.table)
    Refusals.count("203.0.113.7", c.table)
    now = Refusals.minute(DateTime.utc_now())
    assert Refusals.most(now - 2, now + 1, c.table) == {"2001:db8:1:2::/64", 2}
  end

  test "a relay that does not answer in time is asked again after 10 minutes, not each minute",
       c do
    ran("gov-a", from: -600, to: -240)
    server("gov-a", -60)
    stub(DeliveryMock, :deliver, fn _email -> Process.sleep(:infinity) end)

    log = capture_log(fn -> pass("gov-a", c.table, message: 50) end)
    assert log =~ "The mail relay did not answer in time"

    stub_with(DeliveryMock, DeliveryImpl)
    at(after_start(540))
    pass("gov-a", c.table)
    assert mails() == []

    at(after_start(600))
    pass("gov-a", c.table)
    assert length(mails()) == 1
  end

  test "a server taken for gone that writes again is alive, and its end is told when it comes",
       c do
    ran("gov-a", from: -6_000, to: -600)
    server("gov-b", -900)
    assert told?(fn -> pass("gov-b", c.table) end)

    alive("gov-a", -6_000)
    refute told?(fn -> pass("gov-b", c.table) end)

    for seconds <- [60, 120, 180, 240], do: alive("gov-b", -900, at: seconds)
    at(after_start(240))
    assert told?(fn -> pass("gov-b", c.table) end)
  end

  test "a server that ended a week and more ago is told before it is forgotten", c do
    ran("gov-a", from: -9 * 86_400, to: -8 * 86_400)
    server("gov-b", -30)
    refute told?(fn -> pass("gov-b", c.table) end)

    for seconds <- [60, 120, 180], do: alive("gov-b", -30, at: seconds)
    at(after_start(180))
    assert told?(fn -> pass("gov-b", c.table) end)
    assert length(mails()) == 1
    assert [%Server{pod: "gov-b"}] = Ehos.Repo.all(Server)
  end

  test "a message that raises leaves the others to be sent", c do
    other = person_fixture()
    bind_role(other, "ehos.administrator")
    ran("gov-a", from: -600, to: -240)
    server("gov-a", -60)

    stub(DeliveryMock, :deliver, fn email ->
      if email.to == [{"", c.admin.email}],
        do: raise("the relay said something odd"),
        else: DeliveryImpl.deliver(email)
    end)

    assert capture_log(fn -> pass("gov-a", c.table) end) =~ "EHOS did not mail an alert"
    assert mails() |> recipients() == [other.email]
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

    # The slow one answers late: the claim that is another's now stays, and its mail counts.
    :ok = Notice.not_mailed(:refusals, @start)
    refute Notice.claim?(:refusals, after_start(601))
    :ok = Notice.mailed(:refusals, @start)
    assert %Notice{mailed_at: @start} = notice = Notice.get(:refusals)
    assert notice.claimed_at == after_start(600)
    :ok = Notice.not_mailed(:refusals, after_start(600))
    refute Notice.claim?(:refusals, after_start(3_599))

    # Nor does a late one move the time of a later mail back.
    :ok = Notice.mailed(:refusals, after_start(600))
    :ok = Notice.mailed(:refusals, @start)
    assert Notice.get(:refusals).mailed_at == after_start(600)
  end

  ## Helpers

  defp role_changes_told?(c),
    do: capture_log(fn -> pass("gov-a", c.table) end) =~ "roles through the application"

  # `count` decisions of Grace's, through the application, as `opts` say.
  defp change(c, count, opts) do
    {seconds, opts} = Keyword.pop!(opts, :at)

    event =
      struct!(
        %Event{
          occurred_at: after_start(seconds),
          actor_id: c.grace.id,
          via: :api,
          action: "role_binding.revoke",
          outcome: :allowed,
          application_id: c.place.application_id,
          environment_id: c.place.environment_id
        },
        opts
      )

    for _decision <- 1..count, do: Ehos.Repo.insert!(event)
  end

  # Whether an alert is in the log, which other tests write to meanwhile.
  defp told?(pass), do: capture_log(pass) =~ ~r/stopped outside an upgrade|EHOS refused/

  # As the newest server of `pod`.
  defp pass(pod, table, opts \\ []) do
    newest = from s in Server, where: s.pod == ^pod, order_by: [desc: s.started_at], limit: 1
    :ok = Watch.pass(Ehos.Repo.one!(newest).id, [refusals: table] ++ opts)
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
    minute = Refusals.minute(after_start(seconds))

    for key <- [{minute, :all}, {minute, address}],
        do: :ets.update_counter(table, key, times, {key, 0})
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
