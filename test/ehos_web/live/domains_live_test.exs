defmodule EhosWeb.DomainsLiveTest do
  # D-155 (#1371) in the console: the mapped domains, the form that maps one, a mapping's page with
  # its DNS record and copy buttons, a tab for each DNS provider, its state and what to change, and
  # its removal.
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.DomainsFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.DNSZone
  alias Ehos.Domains
  alias Ehos.Domains.Mapping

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

  test "maps a domain from the form and opens its page with the record to make", c do
    {:ok, view, _html} = live(c.conn, ~p"/domains")

    assert has_element?(view, "#allowed-domains", "client.example")
    assert has_element?(view, "#no-domains")

    target = "#{c.application.name}/#{c.production.name}"

    assert {:error, {:live_redirect, %{to: to}}} =
             view
             |> form("#map-form", mapping: %{domain: c.domain, target: target})
             |> render_submit()

    assert to == "/domains/#{c.domain}"

    {:ok, page, _html} = live(c.conn, to)

    assert has_element?(page, "#mapping-state[data-state=waiting_for_dns]")
    assert has_element?(page, "#record-name-other-copy[data-value='#{c.domain}']")
    assert has_element?(page, "#record-value-other-copy[data-value='edge.ehos.test.']")
    assert has_element?(page, "#record-type", "CNAME")

    page |> element("#provider-godaddy") |> render_click()
    assert has_element?(page, "#record-value-godaddy-copy[data-value='edge.ehos.test']")
  end

  test "says a refused domain under its field", c do
    {:ok, view, _html} = live(c.conn, ~p"/domains")
    target = "#{c.application.name}/#{c.production.name}"

    html =
      view
      |> form("#map-form", mapping: %{domain: "ledger.other.example", target: target})
      |> render_submit()

    assert html =~ "The installation does not allow this domain."
    refute Ehos.Repo.exists?(Mapping)
  end

  test "warns before the mapping that the applications calling this one lose its address", c do
    caller = deployed!(c.administrator, c.production, sign_in: [c.application.name])
    {:ok, view, _html} = live(c.conn, ~p"/domains")
    target = "#{c.application.name}/#{c.production.name}"

    view |> form("#map-form", mapping: %{domain: c.domain, target: target}) |> render_change()

    assert has_element?(view, "#named-by", caller.name)
  end

  test "lists a mapping, says what to change while it waits, and removes it", c do
    {:ok, _mapping} =
      Domains.map(c.admin, %{
        "domain" => c.domain,
        "application" => c.application.name,
        "environment" => c.production.name
      })

    DNSZone.stub(%{{c.domain, :cname} => ["elsewhere.example"]},
      host: "ehos.test",
      zones: ["client.example"]
    )

    Ehos.Repo.update_all(from(m in Mapping),
      set: [next_check_at: DateTime.add(DateTime.utc_now(), -1)]
    )

    1 = Domains.check_due()

    {:ok, list, _html} = live(c.conn, ~p"/domains")
    assert has_element?(list, "#domains a", c.domain)

    {:ok, page, _html} = live(c.conn, ~p"/domains/#{c.domain}")

    assert has_element?(
             page,
             "#check-advice",
             "#{c.domain} is a CNAME to elsewhere.example. Change its value to edge.ehos.test."
           )

    assert {:error, {:live_redirect, %{to: "/domains"}}} =
             page |> element("#remove-mapping") |> render_click()

    refute Ehos.Repo.exists?(Mapping)
  end

  test "says why no domain can be mapped on an installation without public certificates", c do
    stub(Ehos.Installation.SettingsMock, :domain_records, fn -> :off end)

    {:ok, view, _html} = live(c.conn, ~p"/domains")

    assert has_element?(view, "#mapping-blocked", "This installation has no public certificates")
    refute has_element?(view, "#map-form")
  end

  @tag evidence: "FM-21"
  test "sends a person without ehos.domain.manage away", %{conn: conn} do
    conn = log_in_person(conn, platform_viewer_fixture())

    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/domains")
  end
end
