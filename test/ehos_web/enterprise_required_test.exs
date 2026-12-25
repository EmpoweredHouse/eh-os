defmodule EhosWeb.EnterpriseRequiredTest do
  # D-247 (#2907): an action of EHOS's API that requires an Enterprise feature which is off is
  # refused as `enterprise_required`, a Conflict: 409 with the feature, its state and the console's
  # sentence for that caller, after the capability, recorded within the bound of refusals that a
  # caller who holds the capability can repeat. The route is a test's own (`EhosWeb.EnterpriseRoute`),
  # since no feature of this release requires one yet.
  #
  # Not async: the licensing node's process reads the clock and the database the test owns, as
  # global mocks and a shared sandbox give them.
  use EhosWeb.ConnCase, async: false, group: :licensing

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
  alias EhosWeb.EnterpriseRequired
  alias EhosWeb.EnterpriseRoute
  alias EhosWeb.EnterpriseWarning

  @moduletag evidence: "D-247"

  @day 86_400
  # 2030-01-15 00:00:00 UTC.
  @start 1_894_665_600
  @node :licensing_api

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
      start_supervised!(
        {Node, name: @node, keys: trusted([key]), features: [ExampleFeature.feature("sso")]},
        id: @node
      )

    _state = :sys.get_state(@node)

    %{
      administrator: administrator,
      reader: reader,
      stranger: person_fixture(),
      key: key,
      sub: Licensing.identifier(),
      clock: clock
    }
  end

  test "an EE license that names the feature lets the action through", c do
    install(c, ee_claims(c.sub, @start))

    assert c.conn |> call(c.reader) |> json_response(200) == %{"done" => true}
  end

  test "a caller without the capability is refused for it first, whatever the license", c do
    assert c.conn |> call(c.stranger) |> json_response(403) == %{
             "error" => "missing_capability",
             "message" => "missing"
           }
  end

  test "a caller with the capability gets 409 with the feature, its state and the sentence for them",
       c do
    install(c, ee_claims(c.sub, @start, features: []))

    assert c.conn |> call(c.reader) |> json_response(409) == %{
             "error" => "enterprise_required",
             "feature" => "sso",
             "state" => "not_licensed",
             "message" =>
               "The example feature sso is an Enterprise feature, and the license in force does " <>
                 "not turn it on. Ask an administrator of EHOS for an Enterprise license that names it."
           }

    assert c.conn |> call(c.administrator) |> json_response(409) == %{
             "error" => "enterprise_required",
             "feature" => "sso",
             "state" => "not_licensed",
             "message" =>
               "The example feature sso is an Enterprise feature, and the license in force does " <>
                 "not turn it on. Install an Enterprise license that names it on the License " <>
                 "page, or with `ehosctl license install <file>`."
           }

    assert [%Event{outcome: :refused, reason: "enterprise_required"} = event | _] =
             refusals()

    assert event.details == %{"feature" => "sso", "state" => "not_licensed"}
  end

  test "the sentence of a lapse gives the day the license ended, and of a later start its day",
       c do
    install(c, claims(c.sub, @start))
    install(c, ee_claims(c.sub, @start, nbf: @start + 3 * @day, exp: @start + 5 * @day))

    assert %{"state" => "starts_later", "message" => starts} =
             c.conn |> call(c.reader) |> json_response(409)

    assert starts ==
             "The example feature sso is an Enterprise feature, and the Enterprise license that " <>
               "turns it on starts on 18 January 2030."

    advance(c.clock, 6 * @day, 5_000)
    read_licenses()

    assert %{"state" => "lapsed", "message" => lapsed} =
             c.conn |> call(c.reader) |> json_response(409)

    assert lapsed ==
             "The Enterprise license ended on 20 January 2030, so the example feature sso adds " <>
               "nothing new. What it set up still holds. Ask an administrator of EHOS for a new " <>
               "Enterprise license."
  end

  test "the body's message is the console's sentence for the state and the caller", c do
    install(c, ee_claims(c.sub, @start, features: []))
    body = c.conn |> call(c.reader) |> json_response(409)

    refused = %{feature: "sso", label: "The example feature sso", state: :not_licensed, date: nil}
    assert body["message"] == EnterpriseRequired.sentence(refused, false)
  end

  test "docs/refusals.md holds the sentence of each state, and each next step" do
    rows =
      "docs/refusals.md"
      |> File.read!()
      |> String.split("\n")
      |> Enum.filter(&String.starts_with?(&1, "| `enterprise_required`, `"))
      |> Map.new(fn row ->
        [code, _kind, why, manager, other] =
          row |> String.trim("|") |> String.split(" | ") |> Enum.map(&String.trim/1)

        [_, state] = Regex.run(~r/`(\w+)`$/, code)
        {String.to_existing_atom(state), Enum.map([why, manager, other], &said/1)}
      end)

    assert Map.keys(rows) |> Enum.sort() == [:lapsed, :not_licensed, :starts_later]

    for {state, [why, manager, other]} <- rows do
      refused = %{
        feature: "sso",
        label: "The example feature sso",
        state: state,
        date: ~D[2030-01-18]
      }

      assert EnterpriseRequired.why(refused) == why
      assert EnterpriseRequired.next(state, true) == manager
      assert EnterpriseRequired.next(state, false) == other
    end
  end

  test "a refusal past the bound of repeated refusals is not recorded", c do
    install(c, ee_claims(c.sub, @start, features: []))
    key = "license.install_refused_in_decision:principal:#{c.reader.id}"
    RateLimits.stub_hits(%{key => {:deny, 0}})

    assert %{"error" => "enterprise_required"} = c.conn |> call(c.reader) |> json_response(409)
    assert_received {:hit, ^key, _window_ms, _limit, 1}
    assert refusals() == []
  end

  # D-247 (#2924): the warning before the Enterprise license ends, as a header of each answer.
  test "an answer to a person's credential says when Enterprise ends, exactly in its windows",
       c do
    install(c, claims(c.sub, @start - @day))
    ends = @start + 40 * @day
    install(c, ee_claims(c.sub, @start, exp: ends))

    for {at, header} <- [
          {ends - 30 * @day - 1, nil},
          {ends - 30 * @day, {"ehos-enterprise-ends", "2030-02-24"}},
          {ends - 1, {"ehos-enterprise-ends", "2030-02-24"}},
          {ends, {"ehos-enterprise-ended", "2030-02-24"}},
          {ends + 30 * @day - 1, {"ehos-enterprise-ended", "2030-02-24"}},
          {ends + 30 * @day, nil}
        ] do
      Agent.update(c.clock, &%{&1 | unix: at})
      conn = call(c.conn, c.reader)

      assert enterprise_headers(conn) == List.wrap(header), "at #{at - ends} seconds from the end"
    end
  end

  test "an answer to a pipeline's, a workload's or an agent's credential carries no warning", c do
    install(c, ee_claims(c.sub, @start, exp: @start + 10 * @day))
    person = Scope.for_person(c.reader)
    workload = %Ehos.Workloads.Workload{id: Ecto.UUID.generate()}
    agent = %Ehos.Agents.Agent{id: Ecto.UUID.generate()}

    identity = %Ehos.DeploymentIdentities.DeploymentIdentity{
      application_id: Ecto.UUID.generate(),
      reaches: []
    }

    warned = build_conn() |> EnterpriseWarning.headers(person, @node) |> sent()
    assert enterprise_headers(warned) == [{"ehos-enterprise-ends", "2030-01-25"}]

    for scope <- [
          Scope.workload(workload),
          Scope.presented(c.reader, workload),
          Scope.deployment_identity(identity, c.reader),
          %Scope{person: agent, via: :api}
        ] do
      assert build_conn()
             |> EnterpriseWarning.headers(scope, @node)
             |> sent()
             |> enterprise_headers() ==
               []
    end
  end

  test "an answer says the end as it is when it is sent, so one that installs a renewal says none",
       c do
    install(c, claims(c.sub, @start - @day))
    install(c, ee_claims(c.sub, @start, exp: @start + 10 * @day))
    person = Scope.for_person(c.reader)

    answer = EnterpriseWarning.headers(build_conn(), person, @node)
    install(c, ee_claims(c.sub, @start, exp: @start + 400 * @day))

    assert answer |> sent() |> enterprise_headers() == []
  end

  defp sent(conn), do: Plug.Conn.send_resp(conn, 200, "")

  defp enterprise_headers(conn),
    do:
      Enum.filter(conn.resp_headers, fn {name, _value} ->
        String.starts_with?(name, "ehos-enterprise")
      end)

  # A cell of the table as a caller reads it, for the example feature on 18 January 2030.
  defp said("—"), do: nil

  defp said(cell) do
    cell
    |> String.replace("`<Label>`", "The example feature sso")
    |> String.replace("`<label>`", "the example feature sso")
    |> String.replace("`<date>`", "18 January 2030")
  end

  defp call(conn, person) do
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

  # Installs through the default node, then has the test's node read the licenses.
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
