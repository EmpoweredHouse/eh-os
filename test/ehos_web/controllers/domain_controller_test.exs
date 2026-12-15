defmodule EhosWeb.DomainControllerTest do
  # D-155 (#1371): the domains mapped to applications through EHOS's API, from the functions the
  # console's Domains pages call: list, one mapping, a new mapping and a removal.
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.DomainsFixtures
  import Hammox

  alias Ehos.DNSZone

  @moduletag :capture_log
  @moduletag evidence: "D-155"

  setup :verify_on_exit!

  setup do
    public_installation()
    DNSZone.stub(%{}, host: "ehos.test", zones: ["client.example"])
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    production = production_fixture()
    application = deployed!(administrator, production)

    %{
      administrator: administrator,
      application: application,
      production: production,
      domain: "#{application.name}.client.example"
    }
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)
    put_req_header(conn, "authorization", "Bearer #{token}")
  end

  test "maps a domain, shows it, lists it and removes it", c do
    body = %{
      "domain" => c.domain,
      "application" => c.application.name,
      "environment" => c.production.name
    }

    created =
      c.conn |> as(c.administrator) |> post(~p"/api/v1/domains", body) |> json_response(201)

    assert %{
             "name" => name,
             "entry" => "web",
             "state" => "waiting_for_dns",
             "record" => %{"name" => name, "type" => "CNAME", "value" => "edge.ehos.test."},
             "check" => nil,
             "named_by" => []
           } = created

    assert name == c.domain

    assert c.conn
           |> as(c.administrator)
           |> get(~p"/api/v1/domains/#{c.domain}")
           |> json_response(200) ==
             created

    assert %{"domains" => [^created]} =
             c.conn |> as(c.administrator) |> get(~p"/api/v1/domains") |> json_response(200)

    assert c.conn
           |> as(c.administrator)
           |> delete(~p"/api/v1/domains/#{c.domain}")
           |> json_response(200) ==
             created

    assert c.conn
           |> as(c.administrator)
           |> get(~p"/api/v1/domains/#{c.domain}")
           |> json_response(404) == %{
             "error" => "not_found",
             "message" =>
               "EHOS does not know this application, environment or domain. Choose one that EHOS lists."
           }
  end

  test "lists only the domains of the application that ?application= names", c do
    other = deployed!(c.administrator, c.production)

    for {application, domain} <- [
          {c.application.name, c.domain},
          {other.name, "#{other.name}.client.example"}
        ] do
      body = %{
        "domain" => domain,
        "application" => application,
        "environment" => c.production.name
      }

      c.conn |> as(c.administrator) |> post(~p"/api/v1/domains", body) |> json_response(201)
    end

    assert %{"domains" => [%{"name" => name, "application" => application}]} =
             c.conn
             |> as(c.administrator)
             |> get(~p"/api/v1/domains?application=#{c.application.name}")
             |> json_response(200)

    assert {name, application} == {c.domain, c.application.name}

    assert c.conn
           |> as(c.administrator)
           |> get(~p"/api/v1/domains?application=nothing")
           |> json_response(200) == %{"domains" => []}
  end

  test "answers a refusal with its code and the console's sentence", c do
    body = %{
      "domain" => "ledger.other.example",
      "application" => c.application.name,
      "environment" => c.production.name
    }

    assert c.conn |> as(c.administrator) |> post(~p"/api/v1/domains", body) |> json_response(422) ==
             %{
               "error" => "not_allowed",
               "message" =>
                 "The installation does not allow this domain. Use a name under an allowed domain."
             }
  end

  # ehos-tools#901: a name with `_` for the application's `-` was refused with no value named.
  test "names the application or the environment it does not know, and how to list them", c do
    body = %{
      "domain" => "ledger.client.example",
      "application" => "ehos_finance",
      "environment" => c.production.name
    }

    assert c.conn |> as(c.administrator) |> post(~p"/api/v1/domains", body) |> json_response(404) ==
             %{
               "error" => "not_found",
               "message" =>
                 ~s(EHOS has no application named "ehos_finance". Run `ehosctl apps` to see the names.)
             }

    body = %{body | "application" => c.application.name, "environment" => "nowhere"}

    assert c.conn |> as(c.administrator) |> post(~p"/api/v1/domains", body) |> json_response(404) ==
             %{
               "error" => "not_found",
               "message" =>
                 ~s(EHOS has no environment named "nowhere". Run `ehosctl env list` to see the names.)
             }

    # The name is said as the audit row keeps it, cut, not as long as the caller sent it.
    long = String.duplicate("a", 500)
    body = %{body | "environment" => long}

    assert %{"message" => message} =
             c.conn
             |> as(c.administrator)
             |> post(~p"/api/v1/domains", body)
             |> json_response(404)

    refute message =~ long
    assert message =~ inspect(Ehos.Audit.given(long))
  end

  @tag evidence: "FM-21"
  test "refuses a person without ehos.domain.manage", c do
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")

    assert c.conn |> as(operator) |> get(~p"/api/v1/domains") |> json_response(403) == %{
             "error" => "forbidden",
             "message" =>
               "Mapping a domain needs ehos.domain.manage. Ask an administrator of EHOS for the role ehos.administrator."
           }
  end
end
