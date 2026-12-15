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
  alias EhosWeb.{DomainLive, DomainsLive}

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
    {:ok, view, _html} = live(c.conn, ~p"/installation/domains/applications")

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
    {:ok, view, _html} = live(c.conn, ~p"/installation/domains/applications")
    target = "#{c.application.name}/#{c.production.name}"

    html =
      view
      |> form("#map-form", mapping: %{domain: "ledger.other.example", target: target})
      |> render_submit()

    assert html =~ "The installation does not allow this domain."
    refute Ehos.Repo.exists?(Mapping)
  end

  test "says in the flash a refusal of the entry, which the form does not show", c do
    {:ok, _mapping} =
      Domains.map(c.admin, %{
        "domain" => c.domain,
        "application" => c.application.name,
        "environment" => c.production.name
      })

    {:ok, view, _html} = live(c.conn, ~p"/installation/domains/applications")
    target = "#{c.application.name}/#{c.production.name}"

    view
    |> form("#map-form", mapping: %{domain: "other.#{c.domain}", target: target})
    |> render_submit()

    assert render(view) =~ "This entry has a mapped domain already."
  end

  test "warns before the mapping that the applications calling this one lose its address", c do
    caller = deployed!(c.administrator, c.production, sign_in: [c.application.name])
    {:ok, view, _html} = live(c.conn, ~p"/installation/domains/applications")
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

    {:ok, list, _html} = live(c.conn, ~p"/installation/domains/applications")
    assert has_element?(list, "#domains td", c.domain)
    assert has_element?(list, ~s(#domains a[data-row-link][href="/domains/#{c.domain}"]))

    {:ok, page, _html} = live(c.conn, ~p"/domains/#{c.domain}")

    assert has_element?(
             page,
             "#check-advice",
             "#{c.domain} is a CNAME to elsewhere.example. Change its value to edge.ehos.test."
           )

    assert has_element?(
             page,
             ~s(#back-to-domains[href="/applications/#{c.application.name}/domains"])
           )

    assert {:error, {:live_redirect, %{to: to}}} =
             page |> element("#remove-mapping") |> render_click()

    assert to == "/applications/#{c.application.name}/domains"

    refute Ehos.Repo.exists?(Mapping)
  end

  test "lists two domains whose names differ only in a dot and a hyphen", c do
    other = deployed!(c.administrator, c.production)

    for {domain, application} <- [
          {"a-b.client.example", c.application},
          {"a.b.client.example", other}
        ] do
      {:ok, _mapping} =
        Domains.map(c.admin, %{
          "domain" => domain,
          "application" => application.name,
          "environment" => c.production.name
        })
    end

    {:ok, list, _html} = live(c.conn, ~p"/installation/domains/applications")

    assert has_element?(list, "#domains td", "a-b.client.example")
    assert has_element?(list, "#domains td", "a.b.client.example")
  end

  test "says why no domain can be mapped on an installation without public certificates", c do
    mock_domain_records(:off)

    {:ok, view, _html} = live(c.conn, ~p"/installation/domains/applications")

    assert has_element?(view, "#mapping-blocked", "This installation has no public certificates")
    refute has_element?(view, "#map-form")
  end

  test "says each state and each refusal in a sentence of its own" do
    states = Mapping.states()
    labels = Enum.map(states, &DomainsLive.state_label/1)
    assert length(Enum.uniq(labels)) == length(states)

    reasons =
      ~w(forbidden not_public values_unknown none_allowed invalid not_allowed public_suffix
         console_host apex unknown_application unknown_environment not_found
         not_production not_public_entry taken entry_taken)a

    sentences = Enum.map(reasons, &DomainsLive.refusal/1)
    assert length(Enum.uniq(sentences)) == length(reasons)
    assert Enum.all?(sentences, &String.ends_with?(&1, "."))
  end

  test "says what to change for each reason a check does not agree" do
    mapping = %{
      name: "ledger.client.example",
      state: :waiting_for_dns,
      record: %{value: "edge.ehos.test."}
    }

    advice = fn check -> DomainLive.advice(Map.put(mapping, :check, check)) end

    assert advice.(%{outcome: :disagrees, reason: :missing, found: []}) ==
             "The name servers give no record at ledger.client.example. Make the CNAME record below."

    assert advice.(%{outcome: :disagrees, reason: :not_cname, found: ["198.51.100.1"]}) ==
             "ledger.client.example has records of its own: 198.51.100.1. Remove them, then " <>
               "make the CNAME record below."

    assert advice.(%{outcome: :disagrees, reason: :edge_address, found: []}) ==
             "edge.ehos.test leads to no address, not to the server of EHOS. Check the DNS " <>
               "records of the installation."

    assert advice.(%{outcome: :disagrees, reason: :aaaa, found: ["2001:db8::1"]}) ==
             "edge.ehos.test has an AAAA record (2001:db8::1). The server answers on its IPv4 " <>
               "address only. Remove the AAAA record."

    assert advice.(%{outcome: :disagrees, reason: :apex, found: []}) ==
             "ledger.client.example is the apex of a DNS zone, which cannot hold a CNAME " <>
               "record. Remove the mapping."

    assert advice.(%{
             outcome: :unknown,
             reason: :no_answer,
             error: "The name server ns1 gave no answer."
           }) ==
             "The name server ns1 gave no answer. EHOS checks again later."

    assert advice.(%{outcome: :agrees, reason: nil, found: []}) == nil
    assert DomainLive.advice(%{mapping | state: :issuing} |> Map.put(:check, nil)) == nil
  end

  test "gives each DNS provider its note, and says each state", c do
    {:ok, _mapping} =
      Domains.map(c.admin, %{
        "domain" => c.domain,
        "application" => c.application.name,
        "environment" => c.production.name
      })

    {:ok, page, _html} = live(c.conn, ~p"/domains/#{c.domain}")

    for {provider, says} <- [
          {"route53", "Route 53 adds the zone."},
          {"cloud-dns", "Keep the trailing dot."},
          {"cloudflare", "DNS only"},
          {"godaddy", "GoDaddy adds the domain."},
          {"other", "turn it off for this record"}
        ] do
      page |> element("#provider-#{provider}") |> render_click()
      assert has_element?(page, "#provider-note", says), provider
    end

    for {state, says} <- [
          issuing: "EHOS waits for the certificate of the domain.",
          switching: "EHOS moves the application to the domain.",
          active: "answers at this domain.",
          failed: "Let's Encrypt gave no certificate for the domain.",
          lost: "The DNS record of the domain changed."
        ] do
      Ehos.Repo.update_all(Mapping, set: [state: state])
      {:ok, page, _html} = live(c.conn, ~p"/domains/#{c.domain}")
      assert has_element?(page, "#mapping-state", says), Atom.to_string(state)
    end
  end

  test "goes back to the list for a domain that is not mapped", c do
    assert {:error, {:redirect, %{to: "/installation/domains/applications"}}} =
             live(c.conn, ~p"/domains/nothing.client.example")
  end

  @tag evidence: "FM-21"
  test "sends a person without ehos.domain.manage away", %{conn: conn} do
    conn = log_in_person(conn, platform_viewer_fixture())

    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/installation/domains/applications")
  end

  defp mock_domain_records(records),
    do: stub(Ehos.Installation.SettingsMock, :domain_records, fn -> records end)
end
