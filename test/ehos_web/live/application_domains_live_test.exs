defmodule EhosWeb.ApplicationDomainsLiveTest do
  # D-155 and D-230 in the console: an application's tab Domains lists only the domains mapped to
  # that application, and maps one to it, under the application's own address.
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.DomainsFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.DNSZone
  alias Ehos.Domains
  alias Ehos.Repo

  @moduletag :capture_log
  @moduletag evidence: "D-155"

  setup :verify_on_exit!

  setup %{conn: conn} do
    public_installation()
    DNSZone.stub(%{}, host: "ehos.test", zones: ["client.example"])
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    production = production_fixture()
    application = deployed!(administrator, production)

    %{
      conn: log_in_person(conn, administrator),
      admin: Scope.for_person(administrator),
      administrator: administrator,
      application: application,
      production: production,
      domain: "#{application.name}.client.example"
    }
  end

  @tag evidence: "D-230"
  test "lists only the domains of the application, under the application's tabs", c do
    other = deployed!(c.administrator, c.production)
    {:ok, _mapping} = Domains.map(c.admin, params(c, c.application, c.domain))
    {:ok, _other} = Domains.map(c.admin, params(c, other, "#{other.name}.client.example"))

    {:ok, view, _html} = live(c.conn, ~p"/applications/#{c.application.name}/domains")

    assert has_element?(view, "#object-tab-domains[aria-current='page']")
    assert has_element?(view, ~s([id="domain-#{c.domain}"]), c.production.name)
    refute has_element?(view, ~s([id="domain-#{other.name}.client.example"]))
  end

  test "maps a domain to the application in the environment chosen", c do
    {:ok, view, _html} = live(c.conn, ~p"/applications/#{c.application.name}/domains")

    assert has_element?(view, "#no-domains", c.application.name)
    assert has_element?(view, "#mapping_target option", c.production.name)

    target = "#{c.application.name}/#{c.production.name}"

    assert {:error, {:live_redirect, %{to: to}}} =
             view
             |> form("#map-form", mapping: %{domain: c.domain, target: target})
             |> render_submit()

    assert to == "/domains/#{c.domain}"
    assert {:ok, %{application: application}} = Domains.get(c.admin, c.domain)
    assert application == c.application.name
  end

  test "offers no environment of another application, and refuses one sent all the same", c do
    # In the same production environment, so that only the tab's own refusal stops the mapping.
    other = deployed!(c.administrator, c.production)
    {:ok, all, _html} = live(c.conn, ~p"/installation/domains/applications")
    assert has_element?(all, ~s(#mapping_target option[value^="#{other.name}/"]))

    {:ok, view, _html} = live(c.conn, ~p"/applications/#{c.application.name}/domains")

    refute has_element?(view, ~s(#mapping_target option[value^="#{other.name}/"]))

    html =
      render_submit(view, "map", %{
        "mapping" => %{"domain" => c.domain, "target" => "#{other.name}/#{c.production.name}"}
      })

    assert html =~ "EHOS does not know this application, environment or domain."
    assert Domains.list(c.admin) == {:ok, []}

    assert [%Event{outcome: :refused, reason: "not_found"}] =
             Repo.all(from e in Event, where: e.action == "domain.map")
  end

  @tag evidence: "FM-21"
  test "is no tab of a person without ehos.domain.manage", c do
    deployer = person_fixture()
    bind_role(deployer, "ehos.platform_operator")
    conn = log_in_person(c.conn, deployer)

    {:ok, view, _html} = live(conn, ~p"/applications/#{c.application.name}")
    refute has_element?(view, "#object-tab-domains")

    assert {:error, {:redirect, _to}} =
             live(conn, ~p"/applications/#{c.application.name}/domains")
  end

  defp params(c, application, domain),
    do: %{
      "domain" => domain,
      "application" => application.name,
      "environment" => c.production.name
    }
end
