defmodule Ehos.Installation.DomainTest do
  # D-158, D-162 (#1282): the company's DNS records for the installation, their state from the last
  # check, the check each day and on a person's request, and the addresses without a certificate.
  use Ehos.DataCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.DNSZone
  alias Ehos.Installation.Domain
  alias Ehos.Installation.Domain.Checked

  @moduletag :capture_log

  # The tests' issuer is https://ehos.test.
  @host "ehos.test"

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{scope: Scope.for_person(administrator), email: administrator.email}
  end

  doctest Ehos.Installation.Domain

  describe "read/1" do
    test "gives each record with its value and purpose, not checked before a first check", c do
      mock_values(DNSZone.values(@host))
      mock_certificates([])

      assert {:ok, reading} = Domain.read(c.scope)

      assert %{host: @host, public_certificates: true, known: true, checked_at: nil} = reading
      assert length(reading.records) == 7
      assert Enum.uniq(Enum.map(reading.records, & &1.state)) == [:unchecked]

      assert hd(reading.records) == %{
               name: @host,
               type: "A",
               value: "203.0.113.10",
               purpose: "Sends the console's host to the server.",
               without: "Without it, no person and no pipeline reaches the console at this host.",
               state: :unchecked,
               found: [],
               advice: nil
             }

      assert reading.addresses == []
    end

    test "says an installation without public certificates has no records", c do
      mock_values(:off)
      mock_certificates([])

      assert {:ok, %{public_certificates: false, known: false, records: []}} =
               Domain.read(c.scope)
    end

    test "says the values are not known when the chart gave none", c do
      mock_values(:unknown)
      mock_certificates([])

      assert {:ok, %{public_certificates: true, known: false, records: []}} = Domain.read(c.scope)
    end

    test "lists each address whose certificate is not ready, with cert-manager's reason", c do
      mock_values(DNSZone.values(@host))

      mock_certificates([
        certificate("web.production.#{@host}", "True", "Ready", "Certificate is up to date"),
        certificate(
          "ledger.staging.#{@host}",
          "False",
          "Issuing",
          "Issuing certificate as Secret does not exist"
        ),
        %{"metadata" => %{"name" => "ehos-tls-api"}}
      ])

      assert {:ok, %{addresses: addresses}} = Domain.read(c.scope)

      assert addresses == [
               %{name: "ehos-tls-api", reason: nil, message: nil},
               %{
                 name: "ledger.staging.#{@host}",
                 reason: "Issuing",
                 message: "Issuing certificate as Secret does not exist"
               }
             ]
    end

    test "says the addresses are unavailable when the cluster cannot be read", c do
      mock_values(:off)

      expect(Ehos.Installation.ClusterMock, :list, fn :address_certificates ->
        {:error, :timeout}
      end)

      assert {:ok, %{addresses: :unavailable}} = Domain.read(c.scope)
    end

    test "does not list the addresses' certificates when asked without them", c do
      mock_values(:off)
      expect(Ehos.Installation.ClusterMock, :list, 0, fn :address_certificates -> {:ok, []} end)

      assert {:ok, %{addresses: :unlisted}} = Domain.read(c.scope, addresses: false)
    end

    test "lists the addresses alone, for someone who may read the domain", c do
      mock_certificates([])
      assert Domain.addresses(c.scope) == {:ok, []}
      assert Domain.addresses(Scope.for_person(person_fixture())) == {:error, :forbidden}
      assert refused("installation.domain_read") == 1
    end

    test "refuses someone without a platform capability, recorded" do
      assert Domain.read(Scope.for_person(person_fixture())) == {:error, :forbidden}
      assert refused("installation.domain_read") == 1
    end
  end

  describe "check_now/1" do
    test "checks every record and keeps who asked", c do
      mock_values(DNSZone.values(@host))
      mock_certificates([])
      DNSZone.stub(DNSZone.made(@host), host: @host)

      assert {:ok, reading} = Domain.check_now(c.scope)

      assert %{zone: "test", servers: ["ns1.dns.example"], error: nil, problems: []} = reading
      assert reading.checked_by == c.email
      assert Enum.uniq(Enum.map(reading.records, &{&1.state, &1.advice})) == [{:there, nil}]

      assert {:ok, ^reading} = Domain.read(c.scope)
    end

    test "says what to change for a record with another value", c do
      mock_values(DNSZone.values(@host))
      mock_certificates([])
      DNSZone.stub(%{DNSZone.made(@host) | {@host, :a} => ["198.51.100.7"]}, host: @host)

      assert {:ok, %{records: [first | _rest]}} = Domain.check_now(c.scope)

      assert {first.state, first.advice} ==
               {:other,
                "Your name servers give 198.51.100.7 in place of this value. Change the value."}
    end

    test "says what to remove at edge.<host>", c do
      mock_values(DNSZone.values(@host))
      mock_certificates([])

      DNSZone.stub(%{DNSZone.made(@host) | {"edge.#{@host}", :a} => ["198.51.100.7"]},
        host: @host
      )

      assert {:ok, %{problems: [problem]}} = Domain.check_now(c.scope)

      assert problem.advice ==
               "edge.ehos.test has a record of its own. A mapped domain points to edge.ehos.test, " <>
                 "so the wildcard *.ehos.test must answer for it. Remove each record at edge.ehos.test."
    end

    test "refuses a second check within a minute, with the seconds to wait", c do
      mock_values(DNSZone.values(@host))
      mock_certificates([])
      DNSZone.stub(DNSZone.made(@host), host: @host)
      now = ~U[2026-11-06 10:00:00.000000Z]
      stub(Ehos.ClockMock, :utc_now, fn -> now end)

      assert {:ok, _reading} = Domain.check_now(c.scope)

      stub(Ehos.ClockMock, :utc_now, fn -> DateTime.add(now, 15) end)
      assert Domain.check_now(c.scope) == {:error, {:too_soon, 45}}

      stub(Ehos.ClockMock, :utc_now, fn -> DateTime.add(now, 60) end)
      assert {:ok, _reading} = Domain.check_now(c.scope)
    end

    test "refuses a check while another one runs", c do
      mock_values(DNSZone.values(@host))
      expect(Ehos.DNSMock, :query, 0, fn _name, _type, _server -> {:error, "unused"} end)
      now = ~U[2026-11-06 10:00:00.000000Z]
      stub(Ehos.ClockMock, :utc_now, fn -> now end)
      Repo.insert!(%Checked{host: @host, claimed_at: DateTime.add(now, -5)})

      assert Domain.check_now(c.scope) == {:error, {:too_soon, 55}}
    end

    test "keeps its claim when it fails, so a failing check still comes at most once a minute",
         c do
      mock_values(DNSZone.values(@host))
      now = ~U[2026-11-06 10:00:00.000000Z]
      stub(Ehos.ClockMock, :utc_now, fn -> now end)
      stub(Ehos.DNSMock, :query, fn _name, _type, _server -> raise "the resolver failed" end)

      assert_raise RuntimeError, "the resolver failed", fn -> Domain.check_now(c.scope) end
      assert Domain.check_now(c.scope) == {:error, {:too_soon, 60}}
    end

    test "reads a record whose value changed since the last check as not checked", c do
      mock_values(DNSZone.values(@host))
      mock_certificates([])
      DNSZone.stub(DNSZone.made(@host), host: @host)
      assert {:ok, _reading} = Domain.check_now(c.scope)

      mock_values(%{DNSZone.values(@host) | address: "198.51.100.7"})

      assert {:ok, %{records: records}} = Domain.read(c.scope)

      assert Enum.map(records, & &1.state) ==
               [:unchecked, :unchecked, :there, :there, :there, :there, :there]
    end

    test "shows nothing of the last check once the values are not known", c do
      mock_values(DNSZone.values(@host))
      mock_certificates([])
      DNSZone.stub(Map.put(DNSZone.made(@host), {@host, :aaaa}, ["2001:db8::10"]), host: @host)
      assert {:ok, %{problems: [_aaaa]}} = Domain.check_now(c.scope)

      mock_values(:unknown)

      assert {:ok, reading} = Domain.read(c.scope)

      assert {reading.zone, reading.servers, reading.problems, reading.checked_at} ==
               {nil, [], [], nil}
    end

    test "refuses without public certificates, and without the values", c do
      mock_values(:off)
      assert Domain.check_now(c.scope) == {:error, :not_public}

      mock_values(:unknown)
      assert Domain.check_now(c.scope) == {:error, :unknown}
    end

    test "refuses someone without a platform capability, recorded, and asks nothing" do
      expect(Ehos.DNSMock, :query, 0, fn _name, _type, _server -> {:error, "unused"} end)

      assert Domain.check_now(Scope.for_person(person_fixture())) == {:error, :forbidden}
      assert refused("installation.domain_check") == 1
    end
  end

  describe "check_due/0" do
    test "checks when there is no check, then not until a day has passed" do
      mock_values(DNSZone.values(@host))
      DNSZone.stub(DNSZone.made(@host), host: @host)
      now = ~U[2026-11-06 10:00:00.000000Z]
      stub(Ehos.ClockMock, :utc_now, fn -> now end)

      assert Domain.check_due() == :checked
      assert %Checked{checked_by: nil, checked_at: ^now} = Repo.get(Checked, @host)

      stub(Ehos.ClockMock, :utc_now, fn -> DateTime.add(now, 23, :hour) end)
      assert Domain.check_due() == :not_due

      stub(Ehos.ClockMock, :utc_now, fn -> DateTime.add(now, 24, :hour) end)
      assert Domain.check_due() == :checked
    end

    test "checks again within the hour when a daily check fails" do
      mock_values(DNSZone.values(@host))
      now = ~U[2026-11-06 10:00:00.000000Z]
      stub(Ehos.ClockMock, :utc_now, fn -> now end)
      stub(Ehos.DNSMock, :query, fn _name, _type, _server -> raise "the resolver failed" end)

      assert_raise RuntimeError, "the resolver failed", fn -> Domain.check_due() end

      DNSZone.stub(DNSZone.made(@host), host: @host)
      stub(Ehos.ClockMock, :utc_now, fn -> DateTime.add(now, 59, :minute) end)
      assert Domain.check_due() == :not_due

      stub(Ehos.ClockMock, :utc_now, fn -> DateTime.add(now, 60, :minute) end)
      assert Domain.check_due() == :checked
    end

    test "checks nothing on an installation without public certificates, or without the values" do
      mock_values(:unknown)
      expect(Ehos.DNSMock, :query, 0, fn _name, _type, _server -> {:error, "unused"} end)
      assert Domain.check_due() == :not_due

      mock_values(:off)
      expect(Ehos.DNSMock, :query, 0, fn _name, _type, _server -> {:error, "unused"} end)

      assert Domain.check_due() == :not_due
    end
  end

  describe "values_from_env/1" do
    test "takes the four values the installer gives" do
      json =
        Jason.encode!(%{
          address: "203.0.113.10",
          challenge: "4f2c._acme-dns.ehos.test",
          consoleAccount: "https://acme-v02.api.letsencrypt.org/acme/acct/1",
          addressesAccount: "https://acme-v02.api.letsencrypt.org/acme/acct/2"
        })

      assert Domain.values_from_env(json) == {:ok, DNSZone.values(@host)}
    end

    test "refuses what is not the four values" do
      message =
        "the DNS records' values are address, challenge, consoleAccount and addressesAccount: " <>
          "an IPv4 address, a DNS name, and two https URLs"

      for json <- [
            ~s({"address":"203.0.113.10"}),
            ~s({"address":"2001:db8::1","challenge":"a.b","consoleAccount":"https://a","addressesAccount":"https://b"}),
            ~s({"address":"203.0.113.10","challenge":"a b","consoleAccount":"https://a","addressesAccount":"https://b"}),
            ~s({"address":"203.0.113.10","challenge":"a.b","consoleAccount":"http://a","addressesAccount":"https://b"})
          ] do
        assert Domain.values_from_env(json) == {:error, message}
      end

      assert Domain.values_from_env("[]") ==
               {:error, "the DNS records' values are not a JSON object"}
    end
  end

  defp refused(action) do
    Repo.aggregate(from(e in Event, where: e.action == ^action and e.outcome == :refused), :count)
  end

  defp certificate(name, status, reason, message) do
    %{
      "metadata" => %{"name" => "ehos-tls-" <> name},
      "spec" => %{"dnsNames" => [name]},
      "status" => %{
        "conditions" => [
          %{"type" => "Ready", "status" => status, "reason" => reason, "message" => message}
        ]
      }
    }
  end

  defp mock_values(said),
    do: stub(Ehos.Installation.SettingsMock, :domain_records, fn -> said end)

  defp mock_certificates(certificates),
    do:
      stub(Ehos.Installation.ClusterMock, :list, fn :address_certificates ->
        {:ok, certificates}
      end)
end
