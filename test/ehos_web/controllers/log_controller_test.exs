defmodule EhosWeb.LogControllerTest do
  # #464: the logs EHOS keeps, through its API, read by the function the console's Logs view calls
  # (D-93, P-4): who may read whose, the answer's shape and its refusals (FM-16, FM-20, FM-21).
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LogStore

  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Repo
  alias EhosWeb.LogsPage

  @moduletag evidence: "D-93"
  @moduletag :capture_log

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    application = Repo.get!(Ehos.Applications.Application, version.application_id)
    staging = environment_fixture()
    production = environment_fixture()

    reader = person_fixture()

    binding =
      bind_role(
        reader,
        "ehos.application_administrator",
        {:application, application.id, staging.id}
      )

    %{
      administrator: administrator,
      reader: reader,
      binding: binding,
      application: application,
      staging: staging,
      production: production
    }
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)
    put_req_header(conn, "authorization", "Bearer #{token}")
  end

  defp logs(c, environment),
    do: ~p"/api/v1/applications/#{c.application.name}/environments/#{environment.name}/logs"

  defp latest do
    Repo.one(
      from e in Event,
        where: e.action == "telemetry.read",
        order_by: [desc: e.occurred_at, desc: e.id],
        limit: 1
    )
  end

  test "reads an application's lines in an environment, newest first, a page at a time", c do
    stub_log_store([
      %{"_time" => "2026-10-13T10:00:02Z", "_msg" => "started", "k8s.pod.name" => "ledger-1"},
      %{"_time" => "2026-10-13T10:00:01Z", "_msg" => "migrated"},
      %{"_time" => "2026-10-13T10:00:00Z", "_msg" => "booting"}
    ])

    conn = c.conn |> as(c.reader) |> get(logs(c, c.staging), %{"limit" => "2", "grep" => "e d"})
    body = json_response(conn, 200)
    assert get_resp_header(conn, "cache-control") == ["no-store"]

    assert body["application"] == c.application.name
    assert body["environment"] == c.staging.name

    assert body["lines"] == [
             %{
               "time" => "2026-10-13T10:00:02Z",
               "message" => "started",
               "fields" => %{"k8s.pod.name" => "ledger-1"}
             },
             %{"time" => "2026-10-13T10:00:01Z", "message" => "migrated", "fields" => %{}}
           ]

    [link] = get_resp_header(conn, "link")
    assert [_all, url] = Regex.run(~r/\A<([^>]+)>; rel="next"\z/, link)
    next = url |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()
    assert %{"grep" => "e d", "limit" => "2", "after" => cursor, "since" => since} = next
    assert is_binary(cursor)
    # The range the first page read, from a time, not again an hour from whenever it is read.
    assert {:ok, _at, 0} = DateTime.from_iso8601(since)
    assert %{outcome: :allowed, via: :api} = latest()

    # Within the application's tenant and its environment's stream, whatever the filters.
    assert_received {:log_store, :query, :applications, stream, logsql}

    assert stream == %{
             "ehos.application" => c.application.name,
             "ehos.environment" => c.staging.name
           }

    assert logsql =~ ~s(*"e d"*)
  end

  test "refuses another environment's lines, and records it (FM-16, FM-21)", c do
    stub_log_store_unasked()

    conn = c.conn |> as(c.reader) |> get(logs(c, c.production))

    assert %{"error" => "forbidden", "message" => message} = json_response(conn, 403)
    # The logs page's sentence, with the capability.
    assert message ==
             LogsPage.refusal(
               {:forbidden, "ehos.telemetry.read",
                "in environment #{c.production.name} of application #{c.application.name}"}
             )

    assert %{outcome: :refused, reason: "missing_capability", via: :api} = latest()
  end

  test "refuses the next reading once the binding is removed (FM-20)", c do
    stub_log_store([])
    assert c.conn |> as(c.reader) |> get(logs(c, c.staging)) |> json_response(200)

    Repo.delete!(%RoleBinding{id: c.binding.id})
    stub_log_store_unasked()

    assert c.conn |> as(c.reader) |> get(logs(c, c.staging)) |> json_response(403)
  end

  test "says what is wrong with the filters", c do
    stub_log_store_unasked()

    conn = c.conn |> as(c.reader) |> get(logs(c, c.staging), %{"since" => "soon"})
    assert %{"error" => "invalid", "message" => message} = json_response(conn, 422)
    assert message =~ "since is a duration"
  end

  test "the logs page keeps the names in a reason that it starts with a capital", _c do
    assert LogsPage.refusal(
             {:invalid, ["deployment names an application's deployment, not EHOS's"]}
           ) ==
             "Deployment names an application's deployment, not EHOS's."
  end

  test "tells someone who could read it that a name is none", c do
    stub_log_store_unasked()

    path = ~p"/api/v1/applications/nothing-here/environments/#{c.staging.name}/logs"
    assert c.conn |> as(c.administrator) |> get(path) |> json_response(404)
    assert c.conn |> as(c.reader) |> get(path) |> json_response(403)
  end

  test "answers 503 when the store does not answer", c do
    stub_log_store_unavailable()

    conn = c.conn |> as(c.reader) |> get(logs(c, c.staging))

    assert json_response(conn, 503) == %{
             "error" => "logs_unavailable",
             "message" =>
               "EHOS cannot read the logs now. The log store did not answer, or this installation keeps no logs. Try again later."
           }
  end

  test "reads EHOS's own lines at the whole platform only", c do
    stub_log_store([%{"_time" => "2026-10-13T10:00:00Z", "_msg" => "operator up"}])

    assert %{"application" => "ehos", "lines" => [%{"message" => "operator up"}]} =
             c.conn |> as(c.administrator) |> get(~p"/api/v1/platform/logs") |> json_response(200)

    assert_received {:log_store, :query, :platform, %{"ehos.application" => "ehos"}, _logsql}

    stub_log_store_unasked()

    assert %{"message" => message} =
             c.conn |> as(c.reader) |> get(~p"/api/v1/platform/logs") |> json_response(403)

    assert message ==
             LogsPage.refusal(
               {:forbidden, "ehos.platform_telemetry.read", "at the whole platform"}
             )
  end

  # D-244: the security tenant, read with a right of its own, which the platform operator lacks.
  test "reads the security lines at the whole platform only", c do
    stub_log_store([
      %{"_time" => "2026-10-13T10:00:00Z", "_msg" => "", "ClientHost" => "203.0.113.7"}
    ])

    assert %{"source" => "security", "lines" => [%{"fields" => %{"ClientHost" => "203.0.113.7"}}]} =
             c.conn
             |> as(c.administrator)
             |> get(~p"/api/v1/platform/security-logs")
             |> json_response(200)

    assert_received {:log_store, :query, :security, %{"ehos.source" => "security"}, _logsql}

    stub_log_store_unasked()

    assert %{"message" => message} =
             c.conn
             |> as(c.reader)
             |> get(~p"/api/v1/platform/security-logs")
             |> json_response(403)

    assert message ==
             LogsPage.refusal(
               {:forbidden, "ehos.security_telemetry.read", "at the whole platform"}
             )
  end
end
