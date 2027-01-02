defmodule EhosWeb.TemplateServiceEntryControllerTest do
  # D-188 (#1744): an environment template's service entries for one application, through EHOS's
  # API, with `Ehos.TemplateEntries`' checks and records. Not async: `Ehos.ServiceCopiesFixtures`
  # makes ephemeral environments.
  use EhosWeb.ConnCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ServiceCopiesFixtures

  @moduletag evidence: "D-188"

  @hosts [%{"host" => "api.office.example.org", "port" => 443}]

  setup do
    c = service_copies()
    service = service_in_production(c, @hosts)
    caller = caller(c)

    deployer = person_fixture()
    bind_role(deployer, "ehos.application_administrator", {:application, service.id})
    owner = person_fixture()
    bind_role(owner, "ehos.process_owner", {:application, caller.id})

    Map.merge(c, %{deployer: deployer, owner: owner})
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  defp entries_path(c),
    do: "/api/v1/applications/#{c.caller}/templates/#{c.template.name}/service-entries"

  defp side_path(c), do: "#{entries_path(c)}/#{c.service}/application"

  test "sets, lists, agrees to the hosts of, and removes a service entry", c do
    assert %{"service_entry" => set} =
             c.conn
             |> as(c.deployer)
             |> post(entries_path(c), %{"service" => c.service, "source" => c.production.name})
             |> json_response(200)

    assert Map.take(set, ["service", "source", "set_by", "hosts", "application_side"]) == %{
             "service" => c.service,
             "source" => c.production.name,
             "set_by" => c.deployer.email,
             "hosts" => ["api.office.example.org:443"],
             "application_side" => "waiting"
           }

    assert %{"service_entry" => agreed} =
             c.conn
             |> as(c.owner)
             |> put(side_path(c), %{"hosts" => ["api.office.example.org:443"]})
             |> json_response(200)

    assert Map.take(agreed, ["application_side", "application_agreed_by", "application_hosts"]) ==
             %{
               "application_side" => "agreed",
               "application_agreed_by" => c.owner.email,
               "application_hosts" => ["api.office.example.org:443"]
             }

    assert %{"service_entries" => [%{"service" => service, "application_side" => "agreed"}]} =
             c.conn |> as(c.owner) |> get(entries_path(c)) |> json_response(200)

    assert service == c.service

    assert %{"service_entry" => %{"application_side" => "waiting"}} =
             c.conn |> as(c.owner) |> delete(side_path(c)) |> json_response(200)

    assert %{"service" => ^service} =
             c.conn
             |> as(c.deployer)
             |> delete("#{entries_path(c)}/#{c.service}")
             |> json_response(200)

    assert %{"service_entries" => []} =
             c.conn |> as(c.owner) |> get(entries_path(c)) |> json_response(200)
  end

  test "answers each refusal with its code", c do
    post_as = fn person, body ->
      c.conn |> as(person) |> post(entries_path(c), body)
    end

    assert %{"error" => "forbidden"} =
             c.owner
             |> post_as.(%{"service" => c.service, "source" => c.production.name})
             |> json_response(403)

    assert %{"error" => "not_production", "message" => message} =
             c.deployer
             |> post_as.(%{"service" => c.service, "source" => "nowhere"})
             |> json_response(409)

    assert message =~ "copies the service from the active version in a production environment"

    assert %{"error" => "not_production"} =
             c.deployer |> post_as.(%{"service" => c.service}) |> json_response(409)

    admin = c.admin.person

    assert %{"error" => "not_a_service"} =
             admin
             |> post_as.(%{"service" => c.caller, "source" => c.production.name})
             |> json_response(422)

    {:ok, _set} =
      Ehos.TemplateEntries.set_service_entry(
        c.admin,
        c.caller,
        c.template.name,
        c.service,
        c.production.name
      )

    assert %{"error" => "hosts_changed"} =
             c.conn
             |> as(c.owner)
             |> put(side_path(c), %{"hosts" => ["other.example.org:443"]})
             |> json_response(409)

    assert %{"error" => "not_found"} =
             c.conn
             |> as(admin)
             |> delete("#{entries_path(c)}/nope-#{System.unique_integer([:positive])}")
             |> json_response(404)
  end
end
