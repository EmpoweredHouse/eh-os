defmodule EhosWeb.TemplateEntryControllerTest do
  # D-161 (#1298): an environment template's role entries and standing people agreement for one
  # application, through EHOS's API, with `Ehos.TemplateEntries`' checks and records. Each test
  # names its template and application uniquely, so it runs beside other modules.
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Environments.Templates

  @moduletag evidence: "D-161"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    name = "tryout#{System.unique_integer([:positive])}"
    version = submit_manifest!(administrator, rename_manifest(manifest_fixture(), name))

    {:ok, template} =
      Templates.create(Scope.for_person(administrator), %{
        "name" => "previews-#{System.unique_integer([:positive])}"
      })

    binder = person_fixture()
    bind_role(binder, "ehos.application_administrator", {:application, version.application_id})

    %{
      application: name,
      template: template.name,
      administrator: administrator,
      binder: binder,
      tester: person_fixture()
    }
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  defp entries_path(c),
    do: "/api/v1/applications/#{c.application}/templates/#{c.template}/role-entries"

  defp people_path(c), do: "/api/v1/applications/#{c.application}/templates/#{c.template}/people"

  test "sets, lists and removes a role entry", c do
    role = "#{c.application}.accountant"

    assert %{"role_entry" => %{"id" => id} = set} =
             c.conn
             |> as(c.binder)
             |> post(entries_path(c), %{"person" => c.tester.id, "role" => role})
             |> json_response(201)

    assert Map.take(set, ["person", "role"]) == %{"person" => c.tester.id, "role" => role}

    assert %{"role_entries" => [listed]} =
             c.conn |> as(c.binder) |> get(entries_path(c)) |> json_response(200)

    assert Map.take(listed, ["id", "person", "person_email", "role", "set_by"]) == %{
             "id" => id,
             "person" => c.tester.id,
             "person_email" => c.tester.email,
             "role" => role,
             "set_by" => c.binder.email
           }

    assert %{"role_entry" => %{"id" => ^id}} =
             c.conn |> as(c.binder) |> delete("#{entries_path(c)}/#{id}") |> json_response(200)

    assert %{"role_entries" => []} =
             c.conn |> as(c.binder) |> get(entries_path(c)) |> json_response(200)
  end

  test "answers each refusal of a role entry with its code", c do
    for {body, status, code} <- [
          {%{"person" => c.tester.id, "role" => "ehos.administrator"}, 422, "platform_role"},
          {%{"person" => c.tester.id, "role" => "office.accountant"}, 422, "wrong_application"},
          {%{"person" => c.tester.id}, 422, "unknown_role"},
          {%{"person" => Ecto.UUID.generate(), "role" => "#{c.application}.accountant"}, 404,
           "not_found"}
        ] do
      assert %{"error" => ^code, "message" => message} =
               c.conn |> as(c.binder) |> post(entries_path(c), body) |> json_response(status)

      assert message != ""
    end

    body = %{"person" => c.tester.id, "role" => "#{c.application}.accountant"}
    c.conn |> as(c.binder) |> post(entries_path(c), body) |> json_response(201)

    assert c.conn |> as(c.binder) |> post(entries_path(c), body) |> json_response(409) == %{
             "error" => "already_set",
             "message" => "The environment template already holds this role entry."
           }

    assert %{"error" => "forbidden"} =
             c.conn |> as(c.tester) |> post(entries_path(c), body) |> json_response(403)

    assert %{"error" => "not_found"} =
             c.conn
             |> as(c.binder)
             |> get("/api/v1/applications/#{c.application}/templates/nothing/role-entries")
             |> json_response(404)
  end

  test "sets, reads and withdraws the standing people agreement", c do
    assert %{"people_agreement" => nil} =
             c.conn |> as(c.administrator) |> get(people_path(c)) |> json_response(200)

    assert %{"application" => app, "template" => template, "people_agreement" => agreement} =
             c.conn |> as(c.administrator) |> post(people_path(c)) |> json_response(200)

    assert {app, template, agreement["agreed_by_id"], agreement["agreed_by"]} ==
             {c.application, c.template, c.administrator.id, c.administrator.email}

    assert %{"people_agreement" => %{"agreed_by" => email}} =
             c.conn |> as(c.administrator) |> get(people_path(c)) |> json_response(200)

    assert email == c.administrator.email

    c.conn |> as(c.administrator) |> delete(people_path(c)) |> json_response(200)

    assert %{"error" => "not_found"} =
             c.conn |> as(c.administrator) |> delete(people_path(c)) |> json_response(404)
  end

  @tag evidence: "D-259"
  test "sets both parts of the standing people agreement, and refuses anything else", c do
    for {list, capabilities} <- [{"company", "check"}, {"application", nil}] do
      assert %{"people_agreement" => %{"list" => ^list, "capabilities" => ^capabilities}} =
               c.conn
               |> as(c.administrator)
               |> post(people_path(c), %{"list" => list, "capabilities" => capabilities})
               |> json_response(200)
    end

    # What an ehosctl older than the parts sends, which keeps them.
    assert %{"people_agreement" => %{"list" => "application", "capabilities" => nil}} =
             c.conn |> as(c.administrator) |> post(people_path(c)) |> json_response(200)

    for body <- [%{"list" => "all"}, %{"lists" => "company"}, %{"capabilities" => "check"}] do
      assert %{"error" => "invalid", "message" => message} =
               c.conn
               |> as(c.administrator)
               |> post(people_path(c), body)
               |> json_response(422)

      assert message =~ "company or application"
    end

    # A body no parser read is not a request that names no part.
    assert %{"error" => "invalid"} =
             c.conn
             |> as(c.administrator)
             |> put_req_header("content-type", "text/plain")
             |> post(people_path(c), ~s({"list": "company"}))
             |> json_response(422)

    assert %{"people_agreement" => %{"list" => "application"}} =
             c.conn |> as(c.administrator) |> get(people_path(c)) |> json_response(200)
  end

  test "refuses the standing people agreement to someone without ehos.people.manage", c do
    assert %{"error" => "forbidden"} =
             c.conn |> as(c.binder) |> post(people_path(c)) |> json_response(403)

    assert %{"error" => "forbidden", "message" => message} =
             c.conn |> as(c.binder) |> get(people_path(c)) |> json_response(403)

    assert message =~ "ehos.people.manage"
  end
end
