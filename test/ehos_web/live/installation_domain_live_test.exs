defmodule EhosWeb.InstallationDomainLiveTest do
  # D-158, D-162 (#1282) in the console: the company's DNS records with their values and copy
  # buttons, a tab for each DNS provider, each record's state and what to change, the addresses
  # without a certificate, and a check on request.
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.DNSZone

  @moduletag :capture_log

  # The tests' issuer is https://ehos.test, in the zone `test`.
  @host "ehos.test"
  @console_caa ~s(0 issue "letsencrypt.org; accounturi=https://acme-v02.api.letsencrypt.org/acme/acct/1; validationmethods=dns-01")

  setup :verify_on_exit!

  setup %{conn: conn} do
    person = platform_viewer_fixture()
    mock_certificates([])
    %{conn: log_in_person(conn, person), person: person}
  end

  test "shows each record with its value, a button that copies it and what it is for", %{
    conn: conn
  } do
    mock_domain_records(DNSZone.values(@host))

    {:ok, view, _html} = live(conn, ~p"/installation/domains")

    assert has_element?(view, "#provider-select option[value=other][selected]")
    assert has_element?(view, "#record-3-name-other-text", "_acme-challenge.ehos.test")
    assert has_element?(view, "#record-3-name-other-copy[data-value='_acme-challenge.ehos.test']")

    assert has_element?(
             view,
             "#record-3-value-other-copy[data-value='4f2c._acme-dns.ehos.test.']"
           )

    assert has_element?(
             view,
             "#record-3",
             "Points Let's Encrypt to the record that acme-dns writes for the console."
           )

    assert has_element?(view, ~s(#record-4-value-other-copy[data-value='#{@console_caa}']))

    assert has_element?(
             view,
             "#record-2-without",
             "Without it, Let's Encrypt cannot read the console's challenge"
           )

    assert has_element?(
             view,
             "#record-6-without",
             "no address gets a new certificate, and none is renewed."
           )

    assert has_element?(view, "#record-0-state[data-state=unchecked]", "Not checked")
    assert has_element?(view, "#last-check", "EHOS has not checked the records yet.")
    assert has_element?(view, "#check-now", "Check records now")
  end

  describe "the provider tabs" do
    setup do
      mock_domain_records(DNSZone.values(@host))
      :ok
    end

    test "give Route 53 the part of each name before the zone", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/installation/domains?provider=route53")

      assert has_element?(view, "#provider-select option[value=route53][selected]")
      assert has_element?(view, "#provider-note", "Open the hosted zone of test.")
      assert has_element?(view, "#record-2-name-route53-copy[data-value='_acme-dns.ehos']")
      assert has_element?(view, "#record-1-name-route53-copy[data-value='*.ehos']")
      assert has_element?(view, ~s(#record-4-value-route53-copy[data-value='#{@console_caa}']))
    end

    test "give Cloud DNS each value with its trailing dot", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/installation/domains?provider=cloud-dns")

      assert has_element?(view, "#provider-note", "Keep the trailing dot of a name.")
      assert has_element?(view, "#record-2-value-cloud-dns-copy[data-value='ehos.test.']")
    end

    test "give Cloudflare a CAA record as three fields, and the A records with no proxy", %{
      conn: conn
    } do
      {:ok, view, _html} = live(conn, ~p"/installation/domains?provider=cloudflare")

      assert has_element?(view, "#record-5-flags-cloudflare-copy[data-value='0']")
      assert has_element?(view, "#record-5-tag-cloudflare-copy[data-value='issuewild']")
      assert has_element?(view, "#record-5-value-cloudflare-copy[data-value=';']")
      assert has_element?(view, "#record-0", "Proxy status: DNS only")
      refute has_element?(view, "#record-2", "Proxy status: DNS only")
      assert has_element?(view, "#provider-note", "Universal SSL")
    end

    test "give GoDaddy each name before the zone, a name in a value without its dot, and a CAA record whole",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/installation/domains?provider=godaddy")

      assert has_element?(view, "#provider-select option[value=godaddy][selected]")
      assert has_element?(view, "#provider-note", "CAA RDATA")
      assert has_element?(view, "#record-2-name-godaddy-copy[data-value='_acme-dns.ehos']")
      assert has_element?(view, "#record-2-value-godaddy-copy[data-value='ehos.test']")

      assert has_element?(
               view,
               "#record-3-value-godaddy-copy[data-value='4f2c._acme-dns.ehos.test']"
             )

      assert has_element?(view, ~s(#record-4-value-godaddy-copy[data-value='#{@console_caa}']))
    end

    test "change when one is chosen, in the page's address", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/installation/domains")

      view |> form("#provider-form") |> render_change(%{"provider" => "cloudflare"})

      assert_patched(view, ~p"/installation/domains?provider=cloudflare")
      assert has_element?(view, "#record-0-name-cloudflare-copy[data-value='ehos']")
    end

    test "stay as they are on a crafted change without a provider", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/installation/domains?provider=cloudflare")

      render_hook(view, "provider", %{})

      assert has_element?(view, "#provider-select option[value=cloudflare][selected]")
    end
  end

  describe "a check on request" do
    test "shows each record correct once the company made all seven", %{
      conn: conn,
      person: person
    } do
      mock_domain_records(DNSZone.values(@host))
      DNSZone.stub(DNSZone.made(@host), host: @host)

      {:ok, view, _html} = live(conn, ~p"/installation/domains")
      view |> element("#check-now") |> render_click()
      render_async(view)

      assert render(view) =~ "EHOS checked the DNS records. 7 of 7 records are correct."
      assert has_element?(view, "#last-check", "for #{person.email}")
      assert has_element?(view, "#last-check", "ns1.dns.example")

      for index <- 0..6,
          do: assert(has_element?(view, "#record-#{index}-state[data-state=there]", "Correct"))

      refute has_element?(view, "#problems")
    end

    test "says, for each record that is not right, what to change", %{conn: conn} do
      mock_domain_records(DNSZone.values(@host))

      DNSZone.stub(
        DNSZone.made(@host)
        |> Map.put({@host, :a}, ["198.51.100.7"])
        |> Map.delete({"*.#{@host}", :a})
        |> Map.put({"*.#{@host}", :cname}, ["lb.hosting.example"])
        |> Map.delete({"_acme-challenge.#{@host}", :cname}),
        host: @host
      )

      {:ok, view, _html} = live(conn, ~p"/installation/domains")
      view |> element("#check-now") |> render_click()
      render_async(view)

      assert has_element?(view, "#record-0-state[data-state=other]", "Another value")

      assert has_element?(
               view,
               "#record-0-advice",
               "Your name servers give 198.51.100.7 in place of this value. Change the value."
             )

      assert has_element?(view, "#record-1-state[data-state=cname]", "A CNAME")
      assert has_element?(view, "#record-1-advice", "Remove the CNAME, then make this record.")
      assert has_element?(view, "#record-3-state[data-state=missing]", "Missing")

      assert has_element?(
               view,
               "#record-3-advice",
               "Your name servers give no CNAME record at _acme-challenge.ehos.test."
             )

      # The wildcard is a CNAME, so edge.<host> no longer answers as it does.
      assert has_element?(view, "#record-2-state[data-state=there]")
      assert render(view) =~ "4 of 7 records are correct."
    end

    test "lists a record to remove", %{conn: conn} do
      mock_domain_records(DNSZone.values(@host))
      DNSZone.stub(Map.put(DNSZone.made(@host), {@host, :aaaa}, ["2001:db8::10"]), host: @host)

      {:ok, view, _html} = live(conn, ~p"/installation/domains")
      view |> element("#check-now") |> render_click()
      render_async(view)

      assert has_element?(
               view,
               "#problem-0-advice[data-kind=aaaa]",
               "ehos.test has an AAAA record (2001:db8::10)."
             )
    end

    test "says why nothing was checked when the name server gives no answer", %{conn: conn} do
      mock_domain_records(DNSZone.values(@host))
      DNSZone.stub(DNSZone.made(@host), host: @host, silent: true)

      {:ok, view, _html} = live(conn, ~p"/installation/domains")
      view |> element("#check-now") |> render_click()
      render_async(view)

      assert has_element?(
               view,
               "#check-error",
               "No name server of test gave an answer"
             )

      assert render(view) =~ "EHOS could not ask every name server. The page says why."

      assert has_element?(view, "#record-0-state[data-state=unchecked]")
    end

    test "is refused again within a minute, with the seconds to wait", %{conn: conn} do
      mock_domain_records(DNSZone.values(@host))
      DNSZone.stub(DNSZone.made(@host), host: @host)
      now = ~U[2026-11-06 10:00:00.000000Z]
      mock_utc_now(now)

      {:ok, view, _html} = live(conn, ~p"/installation/domains")
      view |> element("#check-now") |> render_click()
      render_async(view)

      mock_utc_now(DateTime.add(now, 20))
      view |> element("#check-now") |> render_click()
      render_async(view)

      assert render(view) =~
               "EHOS checked the DNS records less than a minute ago. Check again in 40 seconds."
    end

    test "says a wait of one second in the singular" do
      assert EhosWeb.InstallationDomainLive.refusal({:too_soon, 1}) ==
               "EHOS checked the DNS records less than a minute ago. Check again in 1 second."
    end
  end

  test "says an installation without public certificates needs no records", %{conn: conn} do
    mock_domain_records(:off)

    {:ok, view, _html} = live(conn, ~p"/installation/domains")

    assert has_element?(view, "#no-public-certificates")
    refute has_element?(view, "#domain-records")
    refute has_element?(view, "#check-now")
  end

  test "says how to give the values when EHOS does not know them", %{conn: conn} do
    mock_domain_records(:unknown)

    {:ok, view, _html} = live(conn, ~p"/installation/domains")

    assert has_element?(view, "#values-unknown", "ehosctl install")
    refute has_element?(view, "#check-now")
  end

  test "lists each address whose certificate is not issued yet", %{conn: conn} do
    mock_domain_records(:off)

    mock_certificates([
      %{
        "metadata" => %{"name" => "ehos-tls-ledger"},
        "spec" => %{"dnsNames" => ["ledger.staging.#{@host}"]},
        "status" => %{
          "conditions" => [
            %{
              "type" => "Ready",
              "status" => "False",
              "reason" => "Issuing",
              "message" => "Issuing certificate as Secret does not exist"
            }
          ]
        }
      }
    ])

    {:ok, view, _html} = live(conn, ~p"/installation/domains")
    render_async(view)

    assert has_element?(view, "#address-0", "ledger.staging.ehos.test")
    assert has_element?(view, "#address-0", "Issuing")
  end

  test "says each address has its certificate", %{conn: conn} do
    mock_domain_records(:off)

    {:ok, view, _html} = live(conn, ~p"/installation/domains")
    render_async(view)

    assert has_element?(
             view,
             "#no-addresses",
             "Each address of an application has its certificate."
           )
  end

  # #1292: the first render does not list them, the connected page lists them once, in a task.
  test "lists the addresses' certificates once a view, once the page is connected", %{conn: conn} do
    mock_domain_records(:off)
    mock_list_certificates_telling(self())

    first = conn |> get(~p"/installation/domains") |> html_response(200)

    assert first |> LazyHTML.from_document() |> LazyHTML.query("#no-addresses") |> LazyHTML.text() =~
             "EHOS lists the certificates of the addresses."

    refute_received :listed

    {:ok, view, _html} = live(conn, ~p"/installation/domains")
    render_async(view)

    assert has_element?(
             view,
             "#no-addresses",
             "Each address of an application has its certificate."
           )

    assert_received :listed
    refute_received :listed
  end

  test "says EHOS cannot read the addresses' certificates when the cluster does not answer", %{
    conn: conn
  } do
    mock_domain_records(:off)
    mock_list_certificates({:error, :timeout})

    {:ok, view, _html} = live(conn, ~p"/installation/domains")
    render_async(view)

    assert has_element?(
             view,
             "#no-addresses",
             "EHOS cannot read the certificates of the addresses now."
           )
  end

  test "says EHOS cannot read the addresses' certificates when their list stops", %{conn: conn} do
    mock_domain_records(:off)
    mock_list_certificates_raising("the list stopped")

    {:ok, view, _html} = live(conn, ~p"/installation/domains")
    render_async(view)

    assert has_element?(
             view,
             "#no-addresses",
             "EHOS cannot read the certificates of the addresses now."
           )
  end

  test "opens from the Installation page", %{conn: conn} do
    mock_list_empty()

    mock_domain_records(:off)
    {:ok, view, _html} = live(conn, ~p"/installation")

    # Not followed: the Installation page's reading of the cluster, in a task, can still hold a
    # database connection of this test's sandbox when the page stops.
    assert has_element?(view, "#object-tab-domains[href='/installation/domains']", "Domains")
  end

  test "is refused without a platform capability", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/"}}} =
             conn |> log_in_person(person_fixture()) |> live(~p"/installation/domains")
  end

  defp mock_domain_records(said),
    do: stub(Ehos.Installation.SettingsMock, :domain_records, fn -> said end)

  defp mock_certificates(certificates),
    do:
      stub(Ehos.Installation.ClusterMock, :list, fn :address_certificates ->
        {:ok, certificates}
      end)

  defp mock_list_certificates(answer),
    do: stub(Ehos.Installation.ClusterMock, :list, fn :address_certificates -> answer end)

  # Lists none, and says to the test each time it is asked.
  defp mock_list_certificates_telling(test) do
    stub(Ehos.Installation.ClusterMock, :list, fn :address_certificates ->
      send(test, :listed)
      {:ok, []}
    end)
  end

  defp mock_list_certificates_raising(message),
    do: stub(Ehos.Installation.ClusterMock, :list, fn :address_certificates -> raise message end)

  defp mock_list_empty do
    stub(Ehos.Installation.ClusterMock, :list, fn
      :address_certificates -> {:ok, []}
      _kind -> {:ok, []}
    end)
  end

  defp mock_utc_now(now), do: stub(Ehos.ClockMock, :utc_now, fn -> now end)
end
