defmodule Ehos.Licensing.WarningsTest do
  # D-247 (#2924): the warnings loop mails each enabled person who holds `ehos.license.manage` at
  # the platform 30, 7 and 1 days before an Enterprise license ends and on the day of the lapse,
  # with no license server needed; each message once, claimed again 10 minutes after a claim that
  # was not marked sent, at most 6 times; and it writes the end of a license that ended by time.
  use Ehos.DataCase, async: true, group: :licensing

  import Ecto.Query, only: [from: 2]
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LicensingFixtures
  import ExUnit.CaptureLog
  import Hammox

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.ExampleFeature
  alias Ehos.Licensing
  alias Ehos.Licensing.{ReleaseMock, ServerMock, Store, Warnings}
  alias Ehos.Mailer.{DeliveryImpl, DeliveryMock, SettingsMock}

  @moduletag evidence: "D-247"

  @day 86_400
  @minute 60
  @start 1_894_665_600
  @ends @start + 40 * @day

  setup :verify_on_exit!

  setup do
    key = signing_key()
    stub(ReleaseMock, :keys, fn -> trusted([key]) end)
    stub(ReleaseMock, :features, fn -> [ExampleFeature.feature("sso")] end)
    stub(ServerMock, :address, fn -> nil end)
    at(@start)

    admin = person_fixture()
    bind_role(admin, "ehos.administrator")
    c = %{key: key, admin: Scope.for_person(admin), sub: Licensing.identifier()}
    install(c, claims(c.sub, @start - @day))
    install(c, ee_claims(c.sub, @start, exp: @ends))

    Map.put(c, :email, admin.email)
  end

  test "mails 30, 7 and 1 days before the end and on the day of the lapse, with no license server",
       c do
    for {at, sentence} <- [
          {@ends - 30 * @day, "ends on #{day(@ends)}"},
          {@ends - 7 * @day, "ends on #{day(@ends)}"},
          {@ends - @day, "ends on #{day(@ends)}"},
          {@ends, "ended on #{day(@ends)}"}
        ] do
      at(at - 1)
      :ok = Warnings.tick()
      at(at)
      :ok = Warnings.tick()
      :ok = Warnings.tick()

      assert [%Swoosh.Email{to: [{_name, email}], subject: subject, text_body: text}] = mails()
      assert email == c.email
      assert subject =~ sentence
      assert text =~ "The example feature sso"
      assert text =~ "/installation/license"

      assert %{phoenix_live_view: {EhosWeb.LicenseLive, _action, _opts, _session}} =
               Phoenix.Router.route_info(EhosWeb.Router, "GET", "/installation/license", "")
    end

    at(@ends + 29 * @day)
    :ok = Warnings.tick()
    assert mails() == []
  end

  # The two ticks share the sandbox's connection, so they run one after the other: this shows
  # that a second tick sends nothing more, not the lock between two nodes' connections.
  test "a second tick at the same time sends nothing more" do
    at(@ends - 30 * @day)

    [Task.async(&Warnings.tick/0), Task.async(&Warnings.tick/0)]
    |> Task.await_many()

    assert length(mails()) == 1
  end

  test "after a gap in the loop, sends only the latest threshold due, once", c do
    at(@ends - 3 * @day)
    :ok = Warnings.tick()

    assert [%Swoosh.Email{subject: subject, text_body: text}] = mails()
    assert subject =~ "ends on #{day(@ends)}"
    assert text =~ "3 days"

    at(@ends + 5 * @day)
    :ok = Warnings.tick()

    assert [%Swoosh.Email{to: [{_name, email}], subject: lapsed}] = mails()
    assert email == c.email
    assert lapsed =~ "ended on #{day(@ends)}"
  end

  test "mails only enabled people who hold ehos.license.manage at the platform", c do
    other_admin = person_fixture()
    bind_role(other_admin, "ehos.administrator")

    disabled = person_fixture()
    bind_role(disabled, "ehos.administrator")
    {:ok, _disabled} = Accounts.disable_person(c.admin, disabled)

    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")

    at(@ends - 30 * @day)
    :ok = Warnings.tick()

    assert mails() |> Enum.map(fn %{to: [{_name, email}]} -> email end) |> Enum.sort() ==
             Enum.sort([c.email, other_admin.email])
  end

  test "after a failed delivery, claims the message again 10 minutes later" do
    test = self()

    stub(DeliveryMock, :deliver, fn email ->
      send(test, :tried)
      if tries() == 1, do: {:error, :refused}, else: DeliveryImpl.deliver(email)
    end)

    at(@ends - 30 * @day)

    assert capture_log(fn -> :ok = Warnings.tick() end) =~ "could not send"
    assert_received :tried
    assert mails() == []

    at(@ends - 30 * @day + 9 * @minute)
    :ok = Warnings.tick()
    refute_received :tried

    at(@ends - 30 * @day + 10 * @minute)
    :ok = Warnings.tick()
    assert_received :tried
    assert length(mails()) == 1
  end

  test "claims again a message whose node stopped while it sent" do
    stub(DeliveryMock, :deliver, fn email ->
      if tries() == 1, do: raise("the node stopped"), else: DeliveryImpl.deliver(email)
    end)

    at(@ends - 30 * @day)
    assert capture_log(fn -> :ok = Warnings.tick() end) =~ "not sent"

    at(@ends - 30 * @day + 10 * @minute)
    :ok = Warnings.tick()
    assert length(mails()) == 1
  end

  test "gives up a message after 6 tries, and starts again at the next threshold" do
    test = self()

    stub(DeliveryMock, :deliver, fn _email ->
      send(test, :tried)
      {:error, :refused}
    end)

    log =
      capture_log(fn ->
        for try <- 0..6 do
          at(@ends - 30 * @day + try * 10 * @minute)
          :ok = Warnings.tick()
        end
      end)

    assert log =~ "gave up"
    assert tried() == 6

    at(@ends - 7 * @day)
    _log = capture_log(fn -> :ok = Warnings.tick() end)
    assert tried() == 1
  end

  test "sends no mail at all when the installation sends no mail" do
    stub(SettingsMock, :enabled?, fn -> false end)
    stub(DeliveryMock, :deliver, fn _email -> flunk("no mail is sent") end)

    at(@ends - 30 * @day)
    :ok = Warnings.tick()

    assert Repo.aggregate("licensing_warning_mails", :count) == 0
  end

  test "writes the end of each feature of a license that ended by time, with the version raised" do
    at(@ends + 1)
    version = Store.version()
    :ok = Warnings.tick()

    assert feature_ends() == %{"sso" => @ends}
    assert Store.version() == version + 1

    :ok = Warnings.tick()
    assert Store.version() == version + 1

    # D-266: no person decided it, so the governance plane records it, once, as its own decision.
    assert governance_decisions("license.end") == [%{"features" => ["sso"], "ended_at" => @ends}]
  end

  test "writes the end of a revoked license at the moment it was revoked, and mails the lapse",
       c do
    [jti] = Repo.all(from(l in "licenses", where: l.edition == "ee", select: l.jti))

    at(@start + @day)
    :ok = Store.revoke(:jti, jti, @ends)
    :ok = Warnings.tick()

    assert feature_ends() == %{"sso" => @start + @day}
    assert [%Swoosh.Email{to: [{_name, email}], subject: subject}] = mails()
    assert email == c.email
    assert subject =~ "ended on #{day(@start + @day)}"
  end

  defp feature_ends,
    do: Map.new(Repo.all(from(e in "licensing_feature_ends", select: {e.name, e.ended_at})))

  # The messages the tick delivered to this test's mailbox, which each test reads once.
  defp mails, do: mails([])

  defp mails(acc) do
    receive do
      {:email, %Swoosh.Email{} = email} -> mails([email | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp tries do
    Repo.one(from(m in "licensing_warning_mails", select: max(m.tries)))
  end

  defp tried, do: tried(0)

  defp tried(count) do
    receive do
      :tried -> tried(count + 1)
    after
      0 -> count
    end
  end

  defp install(c, claims) do
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, claims))
    claims
  end

  defp day(unix), do: unix |> DateTime.from_unix!() |> Calendar.strftime("%-d %B %Y")

  defp at(unix), do: stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(unix) end)
end
