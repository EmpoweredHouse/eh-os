defmodule EhosWeb.AuditControllerTest do
  # Stage 7, step 10 (#343): the audit record, a person's activity and their agents through EHOS's
  # API, as the Audit, My activity and My roles pages show them.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Agents
  alias Ehos.Audit
  alias Ehos.Audit.Event
  alias Ehos.Repo

  @moduletag evidence: "D-82"

  setup do
    auditor = person_fixture()
    bind_role(auditor, "ehos.administrator")
    %{auditor: auditor, nobody: person_fixture()}
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  defp refused(action),
    do: Repo.all(from e in Event, where: e.action == ^action and e.outcome == :refused)

  # Rows of a person's own: refusals they were given, each a decision in their name.
  defp refusals!(person, count) do
    for n <- 1..count do
      Audit.refused(Scope.for_person(person), "person.invite", :forbidden,
        capability: "ehos.people.manage",
        details: %{"n" => n}
      )
    end
  end

  # Every row's id, following each page's Link to the end, in at most 50 pages: a cursor that
  # stood still would otherwise walk for ever.
  defp walk(conn, person, path, limit, cursor \\ nil, pages \\ 50) do
    assert pages > 0, "#{path} did not end"
    query = if cursor, do: "?limit=#{limit}&after=#{cursor}", else: "?limit=#{limit}"
    answer = conn |> as(person) |> get(path <> query)
    ids = Enum.map(json_response(answer, 200)["events"], & &1["id"])

    case get_resp_header(answer, "link") do
      [] -> ids
      [_link] -> ids ++ walk(conn, person, path, limit, next_after(answer), pages - 1)
    end
  end

  defp next_after(conn) do
    [link] = get_resp_header(conn, "link")
    [_, url] = Regex.run(~r/<([^>]+)>; rel="next"/, link)
    URI.decode_query(URI.parse(url).query)["after"]
  end

  describe "the audit record" do
    test "lists the newest rows in pages, the next named in a Link header", c do
      # Issuing the credential is a row too, so it comes before the rows read.
      auditor = as(c.conn, c.auditor)
      refusals!(c.nobody, 3)

      conn = get(auditor, ~p"/api/v1/audit?limit=2")
      assert %{"events" => [first, second]} = json_response(conn, 200)

      assert %{
               "action" => "person.invite",
               "outcome" => "refused",
               "reason" => "forbidden",
               "actor" => actor,
               "via" => "console",
               "application" => nil,
               "details" => %{"n" => 3}
             } = first

      assert actor == c.nobody.email
      assert second["details"] == %{"n" => 2}

      after_cursor = next_after(conn)

      assert %{"events" => [third | _]} =
               c.conn
               |> as(c.auditor)
               |> get(~p"/api/v1/audit?limit=2&after=#{after_cursor}")
               |> json_response(200)

      assert third["details"] == %{"n" => 1}
    end

    test "walks rows of the same instant once each, page after page", c do
      at = ~U[2026-10-10 10:00:00.000001Z]

      rows =
        for n <- 1..11 do
          %{
            id: Ecto.UUID.generate(),
            actor_id: c.nobody.id,
            via: :console,
            action: "person.invite",
            outcome: :refused,
            reason: "forbidden",
            details: %{"n" => n},
            # Three rows to an instant, a microsecond apart.
            occurred_at: DateTime.add(at, div(n - 1, 3), :microsecond)
          }
        end

      Repo.insert_all(Event, rows)
      ids = Enum.map(rows, & &1.id)

      expected =
        Repo.all(
          from e in Event,
            where: e.id in ^ids,
            order_by: [desc: e.occurred_at, desc: e.id],
            select: e.id
        )

      for path <- ["/api/v1/audit", "/api/v1/me/activity"], limit <- [1, 2, 4] do
        person = if path == "/api/v1/audit", do: c.auditor, else: c.nobody
        walked = walk(c.conn, person, path, limit) |> Enum.filter(&(&1 in ids))
        assert walked == expected, "#{path} by #{limit}"
      end
    end

    test "narrows to a place and an outcome, and keeps both in the next page", c do
      version = submit_manifest!(c.auditor)
      at = DateTime.add(DateTime.utc_now(), 3600, :second)

      [older, newer] =
        for n <- 1..2 do
          Repo.insert!(%Event{
            occurred_at: DateTime.add(at, n, :second),
            via: :api,
            action: "role_binding.grant",
            outcome: :refused,
            reason: "missing_capability",
            application_id: version.application_id
          })
        end

      refusals!(c.nobody, 1)
      query = [where: "application:office", outcome: "refused", limit: 1]

      conn = c.conn |> as(c.auditor) |> get(~p"/api/v1/audit?#{query}")

      assert [%{"id" => id, "application" => "office", "outcome" => "refused"}] =
               json_response(conn, 200)["events"]

      assert id == newer.id

      assert %{"events" => [%{"id" => next_id}]} =
               c.conn
               |> as(c.auditor)
               |> get(~p"/api/v1/audit?#{Keyword.put(query, :after, next_after(conn))}")
               |> json_response(200)

      assert next_id == older.id
      [link] = get_resp_header(conn, "link")
      assert link =~ "where=application%3Aoffice"
      assert link =~ "outcome=refused"
    end

    test "gives no next page after a page that is not full", c do
      conn = c.conn |> as(c.auditor) |> get(~p"/api/v1/audit?limit=500")
      assert %{"events" => _} = json_response(conn, 200)
      assert get_resp_header(conn, "link") == []
    end

    test "lists only the rows inside the scopes where the record may be read", c do
      version = submit_manifest!(c.auditor)
      application_auditor = person_fixture()

      bind_role(
        application_auditor,
        "ehos.application_administrator",
        {:application, version.application_id}
      )

      refusals!(c.nobody, 1)

      assert %{"events" => events} =
               c.conn |> as(application_auditor) |> get(~p"/api/v1/audit") |> json_response(200)

      assert events != []
      assert Enum.all?(events, &(&1["application"] == "office"))
    end

    test "refuses someone who reads it nowhere, recorded, as the page does", c do
      assert %{"error" => "forbidden", "message" => message} =
               c.conn |> as(c.nobody) |> get(~p"/api/v1/audit") |> json_response(403)

      assert message =~ "ehos.audit.read"
      assert [%Event{reason: "missing_capability", via: :api}] = refused("audit.read")
    end

    test "refuses a page it did not give, before anything is read", c do
      # A time ISO 8601 reads but no row holds, which PostgreSQL could not compare with.
      far =
        Base.url_encode64(Jason.encode!(["-9999-01-01T00:00:00Z", Ecto.UUID.generate()]),
          padding: false
        )

      for query <- [
            "limit=0",
            "limit=501",
            "limit=x",
            "after=nonsense",
            "after=" <> far,
            "where=office",
            "where=application:",
            "outcome=maybe"
          ] do
        assert %{"error" => "invalid"} =
                 c.conn |> as(c.nobody) |> get("/api/v1/audit?" <> query) |> json_response(422)
      end

      assert refused("audit.read") == []
    end
  end

  describe "a person's activity" do
    test "lists what was done in their name and their agents', in pages", c do
      person = as(c.conn, c.nobody)
      {:ok, agent} = Agents.create_agent(Scope.for_person(c.nobody), "helper")
      refusals!(c.nobody, 2)
      _ = Audit.refused(%Scope{person: agent}, "person.invite", :forbidden, details: %{"n" => 9})
      refusals!(c.auditor, 1)

      conn = get(person, ~p"/api/v1/me/activity?limit=2")
      assert %{"events" => [newest, _]} = json_response(conn, 200)
      assert newest["details"] == %{"n" => 9}
      assert newest["actor"] =~ "helper"

      first_page = Enum.map(json_response(conn, 200)["events"], & &1["id"])

      assert %{"events" => rest} =
               c.conn
               |> as(c.nobody)
               |> get(~p"/api/v1/me/activity?after=#{next_after(conn)}")
               |> json_response(200)

      # The next page starts after the first, and holds none of it.
      assert Enum.all?(rest, &(&1["id"] not in first_page))

      actions = Enum.map(rest, & &1["action"])
      assert "agent.create" in actions
      refute Enum.any?(rest, &(&1["actor"] == c.auditor.email))
    end
  end

  describe "a person's agents" do
    test "creates an agent, recorded, and lists it", c do
      assert %{"agent" => %{"name" => "month-closer", "id" => id}} =
               c.conn
               |> as(c.nobody)
               |> post(~p"/api/v1/me/agents", %{name: "month-closer"})
               |> json_response(201)

      assert %{"agents" => [%{"id" => ^id, "name" => "month-closer"}]} =
               c.conn |> as(c.nobody) |> get(~p"/api/v1/me/agents") |> json_response(200)

      assert [%Event{via: :api, subject_id: ^id}] =
               Repo.all(
                 from e in Event, where: e.action == "agent.create" and e.outcome == :allowed
               )
    end

    test "refuses an agent past the cap as a conflict, in My roles' words", c do
      scope = Scope.for_person(c.nobody)
      for n <- 1..Agents.max_agents(), do: {:ok, _} = Agents.create_agent(scope, "a#{n}")

      assert %{"error" => "too_many_agents", "message" => message} =
               c.conn
               |> as(c.nobody)
               |> post(~p"/api/v1/me/agents", %{name: "one more"})
               |> json_response(409)

      assert message == EhosWeb.MyRolesLive.refusal(:too_many_agents)
    end

    test "refuses a name already used, or none, with its fields", c do
      {:ok, _agent} = Agents.create_agent(Scope.for_person(c.nobody), "helper")

      assert %{"error" => "invalid", "fields" => %{"name" => [_]}} =
               c.conn
               |> as(c.nobody)
               |> post(~p"/api/v1/me/agents", %{name: "helper"})
               |> json_response(422)

      for body <- [%{}, %{name: 7}] do
        assert c.conn |> as(c.nobody) |> post(~p"/api/v1/me/agents", body) |> json_response(422) ==
                 %{"error" => "invalid", "message" => "name is required, as text."}
      end

      assert [%Event{reason: "invalid", via: :api}] = refused("agent.create")
    end
  end
end
