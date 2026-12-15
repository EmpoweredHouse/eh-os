defmodule Ehos.DomainsTest do
  # D-155 (#1371): a person who holds ehos.domain.manage maps a domain of the company to the public
  # entry of an application in a production environment; EHOS refuses what D-155 refuses, records
  # each decision, shows the DNS record to make, and moves a mapping to Issuing once its DNS agrees.
  use Ehos.DataCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.DomainsFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.ServedDomains
  alias Ehos.DNSZone
  alias Ehos.Domains
  alias Ehos.Domains.{Check, Checker, Mapping}

  @moduletag evidence: "D-155"
  @moduletag :capture_log

  # The tests' issuer is https://ehos.test; the server's address is DNSZone's.
  @host "ehos.test"
  @edge "edge.ehos.test"
  @address "203.0.113.10"

  setup :verify_on_exit!

  setup do
    public_installation()
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    production = production_fixture()
    application = deployed!(administrator, production)

    %{
      admin: Scope.for_person(administrator),
      administrator: administrator,
      production: production,
      application: application,
      domain: "#{application.name}.client.example"
    }
  end

  doctest Ehos.Domains
  doctest Ehos.Domains.Name

  defp params(c, more \\ %{}) do
    Map.merge(
      %{
        "domain" => c.domain,
        "application" => c.application.name,
        "environment" => c.production.name
      },
      more
    )
  end

  defp zone(records \\ %{}), do: DNSZone.stub(records, host: @host, zones: ["client.example"])

  # The domain as the company makes it: a CNAME to edge.<host>, which leads to the server.
  defp made(domain), do: %{{domain, :cname} => [@edge], {@edge, :a} => [@address]}

  describe "map/3" do
    test "maps a domain to the entry web, waiting for DNS, and records who did it", c do
      zone()

      assert {:ok, mapping} = Domains.map(c.admin, params(c, %{"domain" => " #{c.domain}. "}))

      assert %{
               name: name,
               application: application,
               environment: environment,
               entry: "web",
               state: :waiting_for_dns,
               mapped_by: by,
               record: record,
               check: nil,
               checked_at: nil,
               named_by: []
             } = mapping

      assert {name, application, environment} ==
               {c.domain, c.application.name, c.production.name}

      assert by == c.administrator.email
      assert record == %{name: c.domain, type: "CNAME", value: "edge.ehos.test."}

      assert [%Event{outcome: :allowed, details: details}] = events("domain.map")

      assert details == %{
               "domain" => c.domain,
               "application" => c.application.name,
               "environment" => c.production.name,
               "entry" => "web"
             }
    end

    test "refuses, and records, a target of another application than the one named", c do
      zone()

      assert Domains.map(c.admin, params(c), application: "other") == {:error, :not_found}

      # Before the target is read: an application or an environment EHOS does not know is
      # refused the same way.
      assert Domains.map(
               c.admin,
               params(c, %{"application" => "nobody", "environment" => "nowhere"}),
               application: c.application.name
             ) == {:error, :not_found}

      assert [
               %Event{outcome: :refused, reason: "not_found"},
               %Event{outcome: :refused, reason: "not_found"}
             ] =
               events("domain.map")

      refute Repo.exists?(Mapping)

      assert {:ok, _mapping} = Domains.map(c.admin, params(c), application: c.application.name)
    end

    test "keeps a Unicode domain as its A-label", c do
      zone()

      assert {:ok, %{name: "xn--ksigi-l0a.client.example"}} =
               Domains.map(c.admin, params(c, %{"domain" => "Księgi.client.example"}))
    end

    @tag evidence: "FM-21"
    test "refuses a person without ehos.domain.manage, and records it", c do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")

      assert Domains.map(Scope.for_person(operator), params(c)) == {:error, :forbidden}
      assert [%Event{outcome: :refused, reason: "forbidden"}] = events("domain.map")
      refute Repo.exists?(Mapping)
    end

    test "refuses a domain outside the allowed ones, on a public suffix, or the console's host",
         c do
      zone()
      public_installation(["client.example", "co.uk"])

      for {domain, reason} <- [
            {"ledger.other.example", :not_allowed},
            {"ledger.co.uk", :public_suffix},
            {"example", :invalid},
            {String.duplicate("a", 63) <> "." <> String.duplicate("b.", 70) <> "client.example",
             :invalid}
          ] do
        assert Domains.map(c.admin, params(c, %{"domain" => domain})) == {:error, reason},
               domain
      end

      refute Repo.exists?(Mapping)
    end

    test "refuses the console's host or a name under it, even under an allowed domain", c do
      zone()
      public_installation(["test"])

      assert Domains.map(c.admin, params(c, %{"domain" => "a.ehos.test"})) ==
               {:error, :console_host}
    end

    test "refuses a domain longer than 200 characters", c do
      zone()

      long =
        String.duplicate("a", 60) <>
          "." <>
          String.duplicate("b", 60) <>
          "." <>
          String.duplicate("c", 60) <> "." <> String.duplicate("d", 10) <> ".client.example"

      assert String.length(long) > 200
      assert Domains.map(c.admin, params(c, %{"domain" => long})) == {:error, :invalid}
    end

    test "refuses a zone's apex", c do
      apex = "shop#{System.unique_integer([:positive])}.client.example"
      zone(%{{apex, :ns} => ["ns1.dns.example"]})

      assert Domains.map(c.admin, params(c, %{"domain" => apex})) == {:error, :apex}
    end

    test "says whether a domain is a zone's apex only within its deadline" do
      apex = "shop#{System.unique_integer([:positive])}.client.example"
      zone(%{{apex, :ns} => ["ns1.dns.example"]})
      answerer = DNSZone.answerer()

      mock_slow_query(answerer)

      assert Check.apex(apex, "client.example", Ehos.DNSMock, deadline: 10) == :unknown
      assert Check.apex(apex, "client.example", Ehos.DNSMock) == true
    end

    test "asks the names closest to a domain first, eight at once, and stops at its zone", c do
      deep = "a.b.c.d.e.f.g.h.#{c.domain}"
      DNSZone.stub(%{}, host: @host, zones: ["client.example", "g.h.#{c.domain}"])
      answerer = DNSZone.answerer()
      mock_query_told(answerer, self())

      assert {:ok, %{name: ^deep}} = Domains.map(c.admin, params(c, %{"domain" => deep}))

      asked = collected_soa()
      assert "g.h.#{c.domain}" in asked
      refute "client.example" in asked
    end

    test "refuses a domain mapped twice, and an entry mapped twice", c do
      zone()
      assert {:ok, _mapping} = Domains.map(c.admin, params(c))

      assert Domains.map(c.admin, params(c)) == {:error, :taken}

      assert Domains.map(c.admin, params(c, %{"domain" => "other.#{c.domain}"})) ==
               {:error, :entry_taken}
    end

    test "refuses an ephemeral environment", c do
      zone()
      preview = environment_fixture()

      assert Domains.map(c.admin, params(c, %{"environment" => preview.name})) ==
               {:error, :not_production}
    end

    test "refuses an entry that is not public, or an application with no deployment there", c do
      zone()
      other = production_fixture()

      assert Domains.map(c.admin, params(c, %{"entry" => "admin"})) ==
               {:error, :not_public_entry}

      assert Domains.map(c.admin, params(c, %{"environment" => other.name})) ==
               {:error, :not_public_entry}

      assert Domains.map(c.admin, params(c, %{"application" => "nobody"})) ==
               {:error, :unknown_application}
    end

    # ehos-tools#901: the refusal said "application, environment or domain", and not which.
    test "says whether the application or the environment is the name it does not know", c do
      zone()

      assert Domains.map(c.admin, params(c, %{"environment" => "nowhere"})) ==
               {:error, :unknown_environment}

      assert Domains.map(c.admin, params(c, %{"application" => "ehos_finance"})) ==
               {:error, :unknown_application}
    end

    test "refuses every mapping without public certificates or the values of the records", c do
      zone()
      mock_domain_records(:off)
      assert Domains.map(c.admin, params(c)) == {:error, :not_public}

      mock_domain_records(:unknown)
      assert Domains.map(c.admin, params(c)) == {:error, :values_unknown}
    end

    test "refuses a request that names no application or environment, as not found", c do
      zone()

      assert Domains.map(c.admin, Map.delete(params(c), "application")) == {:error, :not_found}
      assert Domains.map(c.admin, params(c, %{"entry" => 7})) == {:error, :not_public_entry}
    end

    test "names only the applications whose newest deployment there names this one", c do
      zone()
      caller = deployed!(c.administrator, c.production, sign_in: [c.application.name])

      # The caller's newer deployment, still on its way, names it no more.
      newer =
        Repo.one!(
          from d in Ehos.Deployments.Deployment,
            where: d.application_id == ^caller.id and d.environment_id == ^c.production.id
        )

      Repo.insert!(%{
        newer
        | id: nil,
          state: :pending,
          spec: %{"serves" => newer.spec["serves"]},
          inserted_at: nil
      })

      assert {:ok, %{named_by: []}} = Domains.map(c.admin, params(c))
    end

    test "keeps the environment from being removed while a domain is mapped there", c do
      zone()
      {:ok, _mapping} = Domains.map(c.admin, params(c))

      Repo.update_all(
        from(d in Ehos.Deployments.Deployment, where: d.environment_id == ^c.production.id),
        set: [state: :withdrawn]
      )

      assert Ehos.EnvironmentLifecycle.remove(c.admin, c.production, c.production.name) ==
               {:error, :in_use}

      assert [%Event{details: %{"named_by" => ["domain_mappings"]}}] =
               events("environment.remove")
    end

    test "names the applications that call this one at its canonical address", c do
      zone()
      caller = deployed!(c.administrator, c.production, sign_in: [c.application.name])

      assert {:ok, %{named_by: named_by}} = Domains.map(c.admin, params(c))
      assert named_by == [caller.name]
    end
  end

  describe "a deployment" do
    test "cannot name a domain: the manifest has no field for one", c do
      document =
        "test/support/fixtures/manifests/ledger.v2.json"
        |> File.read!()
        |> Jason.decode!()
        |> rename_manifest_v2("named#{System.unique_integer([:positive])}")
        |> Map.put("domains", [c.domain])
        |> Jason.encode!()

      assert Ehos.Applications.submit_manifest(c.admin, document) ==
               {:error, ["\"domains\" is not a field of ehos.manifest/v2"]}
    end
  end

  describe "list/2, get/2 and choices/2" do
    test "list each mapping, and what a domain may be mapped to", c do
      zone()
      {:ok, mapping} = Domains.map(c.admin, params(c))

      assert {:ok, listed} = Domains.list(c.admin)
      assert mapping in listed
      assert Domains.get(c.admin, String.upcase(c.domain)) == {:ok, mapping}
      assert Domains.get(c.admin, "nothing.client.example") == {:error, :not_found}

      assert {:ok, choices} = Domains.choices(c.admin)

      assert %{
               application: c.application.name,
               environment: c.production.name,
               entries: ["web"],
               named_by: []
             } in choices
    end

    test "list only the mappings and choices of one application when it is named", c do
      zone()
      other = deployed!(c.administrator, c.production)
      {:ok, mapping} = Domains.map(c.admin, params(c))

      {:ok, _other} =
        Domains.map(
          c.admin,
          params(c, %{"domain" => "#{other.name}.client.example", "application" => other.name})
        )

      assert Domains.list(c.admin, application: c.application.name) == {:ok, [mapping]}
      assert Domains.list(c.admin, application: "nothing") == {:ok, []}

      assert Domains.choices(c.admin, application: c.application.name) ==
               {:ok,
                [
                  %{
                    application: c.application.name,
                    environment: c.production.name,
                    entries: ["web"],
                    named_by: []
                  }
                ]}
    end

    @tag evidence: "FM-21"
    test "refuse a person without ehos.domain.manage, and record it" do
      scope = Scope.for_person(platform_viewer_fixture())

      assert Domains.list(scope) == {:error, :forbidden}
      assert Domains.get(scope, "a.client.example") == {:error, :forbidden}
      assert Domains.choices(scope) == {:error, :forbidden}
      assert length(events("domain.read")) == 3
    end
  end

  describe "remove/2" do
    test "removes a mapping and records it", c do
      zone()
      {:ok, _mapping} = Domains.map(c.admin, params(c))

      assert {:ok, %{name: name}} = Domains.remove(c.admin, c.domain)
      assert name == c.domain
      refute Repo.exists?(Mapping)
      assert [%Event{outcome: :allowed}] = events("domain.remove")
    end

    @tag evidence: "FM-21"
    test "refuses a person without ehos.domain.manage, and a domain not mapped", c do
      zone()
      {:ok, _mapping} = Domains.map(c.admin, params(c))
      scope = Scope.for_person(platform_viewer_fixture())

      assert Domains.remove(scope, c.domain) == {:error, :forbidden}
      assert Domains.remove(c.admin, "nothing.client.example") == {:error, :not_found}
      assert Repo.exists?(Mapping)
    end

    # #1735: idna 8 refuses a label of digits beside a Hebrew one, which idna 7 mapped.
    test "removes a mapping kept under a name the rules refuse now", c do
      zone()
      {:ok, _mapping} = Domains.map(c.admin, params(c))
      kept = "1.xn--9dbne9b.client.example"
      {1, _} = Repo.update_all(Mapping, set: [name: kept])

      assert {:ok, %{name: ^kept}} = Domains.get(c.admin, kept)
      assert {:ok, %{name: ^kept}} = Domains.remove(c.admin, " 1.XN--9dbne9b.client.example. ")
      refute Repo.exists?(Mapping)
    end
  end

  describe "check_due/1" do
    setup c do
      zone()
      {:ok, _mapping} = Domains.map(c.admin, params(c))
      due!(c.domain)
      :ok
    end

    test "moves a mapping to Issuing once its CNAME leads to the server", c do
      zone(made(c.domain))

      assert Domains.check_due() == 1

      assert {:ok, %{state: :issuing, check: check}} = Domains.get(c.admin, c.domain)
      assert check == %{outcome: :agrees, reason: nil, found: [], error: nil}
    end

    test "keeps it waiting, and says why, when the record is missing or elsewhere", c do
      for {records, reason, found} <- [
            {%{}, :missing, []},
            {%{{c.domain, :cname} => ["elsewhere.example"]}, :other_target,
             ["elsewhere.example"]},
            {%{{c.domain, :a} => ["198.51.100.1"]}, :not_cname, ["198.51.100.1"]},
            {%{{c.domain, :cname} => [@edge], {@edge, :a} => ["198.51.100.1"]}, :edge_address,
             ["198.51.100.1"]},
            {Map.put(made(c.domain), {@edge, :aaaa}, ["2001:db8::1"]), :aaaa, ["2001:db8::1"]}
          ] do
        zone(records)
        due!(c.domain)

        assert Domains.check_due() == 1

        assert {:ok, %{state: :waiting_for_dns, check: check}} = Domains.get(c.admin, c.domain)
        assert check == %{outcome: :disagrees, reason: reason, found: found, error: nil}
      end
    end

    test "waits twice as long after each check that does not agree, at most an hour", c do
      now = DateTime.utc_now()

      waits =
        for _check <- 1..8 do
          due!(c.domain)
          1 = Domains.check_due()
          mapping = Repo.get_by!(Mapping, name: c.domain)
          DateTime.diff(mapping.next_check_at, now, :second)
        end

      assert Enum.map(waits, &round_to_minutes/1) == [2, 4, 8, 16, 32, 60, 60, 60]
    end

    test "finds the zone above an allowed domain that is a name inside its zone", c do
      public_installation(["apps.client.example"])
      other = deployed!(c.administrator, c.production)
      domain = "#{other.name}.apps.client.example"
      zone()

      {:ok, _mapping} =
        Domains.map(c.admin, params(c, %{"domain" => domain, "application" => other.name}))

      due!(domain)
      zone(made(domain))

      Domains.check_due()
      assert {:ok, %{state: :issuing}} = Domains.get(c.admin, domain)
    end

    test "checks a domain no longer under an allowed one at the zone above it", c do
      # A second mapping two labels under the zone, of another entry, due too.
      deeper = "www.#{c.domain}"
      other = deployed!(c.administrator, c.production)
      zone()

      {:ok, _mapping} =
        Domains.map(c.admin, params(c, %{"domain" => deeper, "application" => other.name}))

      due!(deeper)
      zone(made(deeper))
      public_installation(["other.example"])

      Domains.check_due()
      assert {:ok, %{state: :issuing}} = Domains.get(c.admin, deeper)
    end

    test "an unknown answer of the name servers changes no state", c do
      DNSZone.stub(made(c.domain), host: @host, zones: ["client.example"], silent: true)

      assert Domains.check_due() == 1

      assert {:ok, %{state: :waiting_for_dns, check: %{outcome: :unknown, reason: :no_answer}}} =
               Domains.get(c.admin, c.domain)
    end

    test "checks nothing that is not due, and nothing without public certificates", c do
      zone(made(c.domain))
      mock_domain_records(:off)
      assert Domains.check_due() == 0

      public_installation()

      {1, _rows} =
        Repo.update_all(Mapping, set: [next_check_at: DateTime.add(DateTime.utc_now(), 60)])

      assert Domains.check_due() == 0
      assert {:ok, %{state: :waiting_for_dns}} = Domains.get(c.admin, c.domain)
    end
  end

  # D-155: from Issuing on, a mapping is in the spec of its application's deployments there, and
  # what the operator reports of it moves it on, sign-in following.
  describe "on the cluster" do
    setup c do
      zone(made(c.domain))
      {:ok, _mapping} = Domains.map(c.admin, params(c))
      due!(c.domain)
      1 = Domains.check_due()
      :ok
    end

    test "writes a mapping at Issuing into the spec its deployments are written with", c do
      assert served(c).domains == [spec_domain(c, false, false)]
      assert hosts(c) == {canonical(), []}
    end

    test "moves the entry PHX_HOST names through Switching to Active, sign-in with it", c do
      reported!(c, [report(c, %{"ready" => "True"})], [])
      assert Domains.advance() == 1
      assert mapping(c).state == :switching
      assert hosts(c) == {canonical(), []}

      assert Domains.check_due() == 1
      assert %{state: :switching, switched: true} = mapping(c)
      assert served(c).domains == [spec_domain(c, true, false)]
      assert hosts(c) == {canonical(), ["https://#{c.domain}"]}

      reported!(c, [report(c, %{"ready" => "True"})], [spec_domain(c, true, false)])
      assert Domains.advance() == 1
      assert mapping(c).state == :active
      assert hosts(c) == {"https://#{c.domain}", []}
    end

    test "sends one back to Waiting for DNS when DNS disagrees at Switching", c do
      reported!(c, [report(c, %{"ready" => "True"})], [])
      1 = Domains.advance()
      zone(%{})

      assert Domains.check_due() == 1
      assert %{state: :waiting_for_dns, switched: false} = mapping(c)
      assert served(c).domains == []
    end

    test "fails one whose issuance failed, and takes it out of the spec", c do
      certificate = %{
        "ready" => "False",
        "reason" => "Failed",
        "message" => "The order failed",
        "failedIssuanceAttempts" => 1
      }

      reported!(c, [report(c, certificate)], [])

      assert Domains.advance() == 1

      assert {:ok, %{state: :failed, failure: "Failed: The order failed"}} =
               Domains.get(c.admin, c.domain)

      assert served(c).domains == []
    end

    test "loses an active one after two checks in a row disagree, and stops sign-in there", c do
      active!(c)
      zone(%{})

      due!(c.domain)
      1 = Domains.check_due()
      assert mapping(c).state == :active

      due!(c.domain)
      1 = Domains.check_due()
      assert mapping(c).state == :lost
      # #2029: the addresses EHOS shows leave a lost domain out.
      assert served(c).domains == [spec_domain(c, true, false, true)]
      assert hosts(c) == {canonical(), []}
    end

    # #2029: a row written before EHOS wrote "lost" gets it on the next check.
    test "serves an active one again on each check, so a row written before gets lost", c do
      active!(c)
      zone(made(c.domain))
      before = Map.delete(spec_domain(c, true, false), "lost")
      :ok = Deployments.serve_domains(c.application.id, c.production.id, [before])

      due!(c.domain)
      assert Domains.check_due() == 1
      assert mapping(c).state == :active
      assert served(c).domains == [spec_domain(c, true, false)]

      # A check that changes nothing writes nothing.
      written = Repo.get_by!(ServedDomains, application_id: c.application.id).updated_at
      due!(c.domain)
      assert Domains.check_due() == 1
      assert Repo.get_by!(ServedDomains, application_id: c.application.id).updated_at == written
    end

    # #2029: what the addresses EHOS shows read follows Lost, a row written before it included.
    test "serves a lost one again on each check, and once it recovers", c do
      active!(c)
      zone(%{})

      for _check <- 1..2 do
        due!(c.domain)
        assert Domains.check_due() == 1
      end

      assert mapping(c).state == :lost
      before = Map.delete(spec_domain(c, true, false), "lost")
      :ok = Deployments.serve_domains(c.application.id, c.production.id, [before])

      due!(c.domain)
      assert Domains.check_due() == 1
      assert served(c).domains == [spec_domain(c, true, false, true)]

      zone(made(c.domain))
      reported!(c, [report(c, %{"ready" => "True"})], [spec_domain(c, true, false)])

      for _check <- 1..2 do
        due!(c.domain)
        assert Domains.check_due() == 1
      end

      assert mapping(c).state == :active
      assert served(c).domains == [spec_domain(c, true, false)]
    end

    test "removes a switched one in steps, sign-in at both until the rollout back", c do
      active!(c)

      assert {:ok, %{removing: true}} = Domains.remove(c.admin, c.domain)
      assert served(c).domains == [spec_domain(c, true, true)]
      assert hosts(c) == {canonical(), ["https://#{c.domain}"]}
      assert Domains.advance() == 0

      reported!(c, [report(c, %{"ready" => "True"}, %{"canonical" => "Served"})], [])
      assert Domains.advance() == 1
      assert %{removal: :rollback, switched: false} = mapping(c)
      assert served(c).domains == [spec_domain(c, false, true)]
      assert hosts(c) == {canonical(), ["https://#{c.domain}"]}

      reported!(c, [], [spec_domain(c, false, true)])
      assert Domains.advance() == 1
      refute Repo.exists?(Mapping)
      assert served(c).domains == []
      assert hosts(c) == {canonical(), []}
    end

    test "removes one never switched at once, and takes it and its report out of the spec", c do
      reported!(c, [report(c, %{"ready" => "True"})], [spec_domain(c, false, false)])

      assert {:ok, %{removing: false}} = Domains.remove(c.admin, c.domain)
      refute Repo.exists?(Mapping)
      assert served(c) == %{domains: [], reported: [], available: []}
    end

    test "finishes the removal of a mapping whose entry no longer serves, once it no longer runs",
         c do
      active!(c)

      {1, _rows} =
        Repo.update_all(from(m in Mapping, where: m.name == ^c.domain), set: [entry: "api"])

      {:ok, %{removing: true}} = Domains.remove(c.admin, c.domain)

      running = %{"entry" => "api", "name" => c.domain, "switched" => true, "removing" => false}
      reported!(c, [], [running])
      assert Domains.advance() == 0
      assert Repo.exists?(Mapping)

      reported!(c, [], [])
      assert Domains.advance() == 1
      refute Repo.exists?(Mapping)
    end

    test "keeps checking the DNS of a removal, and stops sign-in there once it is lost", c do
      active!(c)
      {:ok, %{removing: true}} = Domains.remove(c.admin, c.domain)
      zone(%{})

      for _check <- 1..2 do
        due!(c.domain)
        assert Domains.check_due() == 1
      end

      assert %{state: :lost, removal: :canonical} = mapping(c)
      assert hosts(c) == {canonical(), []}
    end

    test "checks an active mapping never switched every hour, without a failed pass", c do
      {1, _rows} =
        Repo.update_all(from(m in Mapping, where: m.name == ^c.domain),
          set: [state: :active, switched: false]
        )

      due!(c.domain)

      assert Checker.pass() == 1
      assert %{state: :active, agreed: 1} = mapping(c)
    end
  end

  defp served(c), do: Deployments.served_domains(c.application.id, c.production.id)

  defp mapping(c), do: Repo.get_by!(Mapping, name: c.domain)

  defp canonical, do: "https://canonical.example"

  defp hosts(c), do: Domains.return_hosts(c.application.id, c.production.id, "web", canonical())

  defp spec_domain(c, switched, removing, lost \\ false),
    do: %{
      "entry" => "web",
      "name" => c.domain,
      "switched" => switched,
      "removing" => removing,
      "lost" => lost
    }

  defp report(c, certificate, fields \\ %{}),
    do: Map.merge(%{"entry" => "web", "name" => c.domain, "certificate" => certificate}, fields)

  # What the deployments' poller keeps of the operator's status.
  defp reported!(c, reported, available) do
    {1, _rows} =
      Repo.update_all(
        from(s in ServedDomains,
          where: s.application_id == ^c.application.id and s.environment_id == ^c.production.id
        ),
        set: [reported: reported, available: available]
      )
  end

  defp active!(c) do
    {1, _rows} =
      Repo.update_all(from(m in Mapping, where: m.name == ^c.domain),
        set: [state: :active, switched: true]
      )

    :ok =
      Deployments.serve_domains(c.application.id, c.production.id, [spec_domain(c, true, false)])
  end

  defp due!(domain) do
    {1, _rows} =
      Repo.update_all(from(m in Mapping, where: m.name == ^domain),
        set: [next_check_at: DateTime.add(DateTime.utc_now(), -1)]
      )
  end

  defp collected_soa(asked \\ []) do
    receive do
      {:soa, name} -> collected_soa([name | asked])
    after
      0 -> asked
    end
  end

  defp round_to_minutes(seconds), do: round(seconds / 60)

  defp events(action),
    do: Repo.all(from e in Event, where: e.action == ^action, order_by: e.occurred_at)

  defp mock_domain_records(said),
    do: stub(Ehos.Installation.SettingsMock, :domain_records, fn -> said end)

  defp mock_slow_query(answerer) do
    stub(Ehos.DNSMock, :query, fn name, type, server ->
      Process.sleep(20)
      answerer.(name, type, server)
    end)
  end

  defp mock_query_told(answerer, test) do
    stub(Ehos.DNSMock, :query, fn name, type, server ->
      if type == :soa, do: send(test, {:soa, name})
      answerer.(name, type, server)
    end)
  end
end
