defmodule EhosWeb.LicenseComponentsTest do
  # D-247 (#2923): a card of an Enterprise feature that is off says why under its head, in the
  # words of the refusal, with the License page as a link only for a person who may install a
  # license; a control that adds something is stopped but keeps the keyboard's focus and names the
  # notice, and its click or Enter is refused and changes nothing; a control that removes stays
  # enabled after a lapse. The card and the page are a test's own (`EhosWeb.EnterpriseOffLive`,
  # `EhosWeb.EnterpriseOffNewLive`), since no feature of this release has one yet.
  #
  # Not async: the test starts the licensing node's process under its own name, as a release
  # starts it, and that process reads the clock and the database the test owns, as global mocks
  # and a shared sandbox give them.
  use EhosWeb.ConnCase, async: false, group: :licensing

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LicensingFixtures
  import Ecto.Query
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.ExampleFeature
  alias Ehos.Licensing
  alias Ehos.Licensing.{Node, ReleaseMock}
  alias Ehos.RateLimits
  alias Ehos.Repo
  alias EhosWeb.{EnterpriseOffLive, EnterpriseOffNewLive, EnterpriseRoute}

  @moduletag evidence: "D-247"

  @day 86_400
  # 2030-01-15 00:00:00 UTC.
  @start 1_894_665_600
  @node Node

  setup :verify_on_exit!

  setup do
    Hammox.set_mox_global()
    key = signing_key()
    stub(ReleaseMock, :keys, fn -> trusted([key]) end)
    stub(ReleaseMock, :features, fn -> [ExampleFeature.feature("sso")] end)

    clock = start_supervised!({Agent, fn -> %{unix: @start, monotonic: 0} end})
    stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(Agent.get(clock, & &1.unix)) end)
    stub(Ehos.ClockMock, :monotonic_ms, fn -> Agent.get(clock, & &1.monotonic) end)
    RateLimits.stub_hits()

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    reader = person_fixture()
    bind_role(reader, "ehos.people_reader")

    _pid =
      start_supervised!({Node, keys: trusted([key]), features: [ExampleFeature.feature("sso")]})

    _state = :sys.get_state(@node)

    %{
      administrator: administrator,
      reader: reader,
      key: key,
      sub: Licensing.identifier(),
      clock: clock
    }
  end

  test "a feature the license does not turn on says why, and what to do for a person who may not install a license",
       c do
    install(c, ee_claims(c.sub, @start, features: []))
    view = card(c, c.reader)

    assert has_element?(view, "#sso-off[data-state=not_licensed] .hero-lock-closed")
    assert notice(view) == documented(:not_licensed, false)
    refute has_element?(view, "#sso-off a")
  end

  test "for a person who holds ehos.license.manage, the next step links the License page", c do
    install(c, ee_claims(c.sub, @start, features: []))
    view = card(c, c.administrator)

    assert notice(view) == documented(:not_licensed, true)
    assert has_element?(view, ~s(#sso-off a[href="/installation/license"]), "License page")
    assert has_element?(view, "#sso-off code", "ehosctl license install <file>")
  end

  test "a license that starts later gives its day, and no next step for anyone", c do
    install(c, claims(c.sub, @start))
    install(c, ee_claims(c.sub, @start, nbf: @start + 3 * @day, exp: @start + 5 * @day))

    for person <- [c.reader, c.administrator] do
      view = card(c, person)
      assert has_element?(view, "#sso-off[data-state=starts_later]")
      assert notice(view) == documented(:starts_later, false)
    end
  end

  test "after a lapse the card gives the day the license ended, and its control that removes still works",
       c do
    install(c, claims(c.sub, @start))
    install(c, ee_claims(c.sub, @start, exp: @start + 5 * @day))
    advance(c.clock, 6 * @day, 5_000)
    read_licenses()

    assert notice(card(c, c.reader)) == documented(:lapsed, false)

    view = card(c, c.administrator)
    assert notice(view) == documented(:lapsed, true)
    assert has_element?(view, ~s(#add-button[aria-disabled="true"]))
    refute has_element?(view, "#remove-button[aria-disabled]")
    refute has_element?(view, "#remove-button[disabled]")

    view |> element("#remove-button") |> render_click()
    assert has_element?(view, "#removed", "1")
  end

  test "a stopped control keeps the keyboard's focus and names the notice", c do
    install(c, ee_claims(c.sub, @start, features: []))
    view = card(c, c.reader)

    for control <- ["#add-button", "#add-submit"] do
      assert has_element?(view, ~s(#{control}[aria-disabled="true"][aria-describedby="sso-off"]))
      refute has_element?(view, "#{control}[disabled]")
      assert has_element?(view, "button#{control}")
    end
  end

  test "a click on a stopped control, and Enter in its form, are refused with the sentence and change nothing",
       c do
    install(c, ee_claims(c.sub, @start, features: []))
    view = card(c, c.reader)

    view |> element("#add-button") |> render_click()
    assert has_element?(view, "#added", "0")
    assert refusal(view) == notice(view)

    view |> form("#add-form", provider: %{name: "office"}) |> render_submit()
    assert has_element?(view, "#added", "0")

    assert [%Event{reason: "enterprise_required", details: details}, _second] = refusals()
    assert details == %{"feature" => "sso", "state" => "not_licensed"}
  end

  test "the page that only adding leads to refuses in its mount while the feature is off", c do
    install(c, ee_claims(c.sub, @start, features: []))

    assert {:error, {:redirect, %{to: "/", flash: %{"error" => sentence}}}} =
             live_isolated(c.conn, EnterpriseOffNewLive, session: session(c.reader))

    assert sentence == plain(documented(:not_licensed, false))
  end

  test "with the feature on, the card has no notice, nothing is stopped, and adding works", c do
    install(c, ee_claims(c.sub, @start, features: ["sso"]))
    view = card(c, c.reader)

    refute has_element?(view, "#sso-off")
    refute has_element?(view, "#add-button[aria-disabled]")

    view |> element("#add-button") |> render_click()
    assert has_element?(view, "#added", "1")

    assert {:ok, _view, _html} =
             live_isolated(c.conn, EnterpriseOffNewLive, session: session(c.reader))
  end

  test "the card is drawn without waiting for the licenses' read, also past the hour that memory saying on counts",
       c do
    install(c, ee_claims(c.sub, @start, features: ["sso"]))
    advance(c.clock, 0, :timer.hours(2))
    # The node's process takes no call: an action's `require/1` would wait for it, and fail.
    :ok = :sys.suspend(@node)
    on_exit(fn -> if Process.whereis(@node), do: :sys.resume(@node) end)

    view = card(c, c.reader)
    :ok = :sys.resume(@node)

    refute has_element?(view, "#sso-off")
    refute has_element?(view, "#add-button[aria-disabled]")
  end

  test "in each state, the notice says what the API's body says, for each reader, with a link only for one who may install",
       c do
    install(c, ee_claims(c.sub, @start, features: []))
    assert_says_what_the_api_says(c, "not_licensed")

    install(c, ee_claims(c.sub, @start, nbf: @start + 3 * @day, exp: @start + 5 * @day))
    assert_says_what_the_api_says(c, "starts_later")

    advance(c.clock, 6 * @day, 5_000)
    read_licenses()
    assert_says_what_the_api_says(c, "lapsed")
  end

  defp assert_says_what_the_api_says(c, state) do
    for person <- [c.reader, c.administrator] do
      assert %{"state" => ^state, "message" => message} =
               c.conn |> api(person) |> json_response(409)

      view = card(c, person)
      assert notice(view) == plain(message)

      assert has_element?(view, "#sso-off a") ==
               (person == c.administrator and state != "starts_later")
    end
  end

  defp card(c, person) do
    {:ok, view, _html} = live_isolated(c.conn, EnterpriseOffLive, session: session(person))
    view
  end

  defp session(person), do: %{"person_id" => person.id}

  # The notice's text as a person reads it.
  defp notice(view), do: view |> element("#sso-off") |> render() |> text()

  defp refusal(view), do: view |> element("#refusal") |> render() |> text() |> plain()

  defp text(html),
    do: html |> LazyHTML.from_fragment() |> LazyHTML.text() |> String.split() |> Enum.join(" ")

  # The sentence of a state in docs/refusals.md, for the example feature on 20 January 2030 or the
  # day its license starts, as the console shows it: a command without its backticks.
  defp documented(state, manages?) do
    [why, manager, other] =
      "docs/refusals.md"
      |> File.read!()
      |> String.split("\n")
      |> Enum.find(&String.starts_with?(&1, "| `enterprise_required`, `#{state}` |"))
      |> String.trim("|")
      |> String.split(" | ")
      |> Enum.map(&String.trim/1)
      |> Enum.drop(2)

    date = if state == :starts_later, do: "18 January 2030", else: "20 January 2030"
    next = if manages?, do: manager, else: other

    [why, next]
    |> Enum.reject(&(&1 == "—"))
    |> Enum.map_join(" ", &said(&1, date))
    |> plain()
  end

  defp said(cell, date) do
    cell
    |> String.replace("`<Label>`", "The example feature sso")
    |> String.replace("`<label>`", "the example feature sso")
    |> String.replace("`<date>`", date)
  end

  defp plain(sentence), do: String.replace(sentence, "`", "")

  defp api(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("accept", "application/json")
    |> Plug.Conn.assign(:licensing_node, @node)
    |> Map.merge(%{
      method: "POST",
      request_path: "/api/v1/example",
      path_info: ~w(api v1 example)
    })
    |> EnterpriseRoute.call(EnterpriseRoute.init([]))
  end

  defp refusals do
    Repo.all(
      from e in Event,
        where: e.action == "license.install" and e.outcome == :refused,
        order_by: [desc: e.occurred_at]
    )
  end

  # Installs, then has the node read the licenses.
  defp install(c, claims) do
    admin = Scope.for_person(c.administrator)
    assert {:ok, _reading} = Licensing.install(admin, sign(c.key, claims))
    advance(c.clock, 0, 5_000)
    read_licenses()
  end

  # The node reads now, not inside the action's transaction: in the test's sandbox it would wait
  # for the one connection that transaction holds.
  defp read_licenses do
    _ = Node.enabled?("sso", @node)
    _state = :sys.get_state(@node)
  end

  defp advance(clock, seconds, ms),
    do:
      Agent.update(clock, fn time ->
        %{unix: time.unix + seconds, monotonic: time.monotonic + ms}
      end)
end
