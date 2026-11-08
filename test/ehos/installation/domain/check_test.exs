defmodule Ehos.Installation.Domain.CheckTest do
  # D-158, D-162 (#1282): each record's state at the company's name servers, and what is there that
  # must not be, from the questions the installer asks.
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.DNSZone
  alias Ehos.Installation.Domain
  alias Ehos.Installation.Domain.Check

  setup :verify_on_exit!

  @host "ehos.client.example"
  @console_caa {0, "issue",
                "letsencrypt.org; accounturi=https://acme-v02.api.letsencrypt.org/acme/acct/1; validationmethods=dns-01"}

  test "finds each record there when the company made all seven" do
    DNSZone.stub(DNSZone.made())

    assert %{zone: "client.example", servers: ["ns1.dns.example"], error: nil, problems: []} =
             result = run()

    assert Enum.map(result.records, &{&1.name, &1.type, &1.state}) == [
             {@host, "A", :there},
             {"*.#{@host}", "A", :there},
             {"_acme-dns.#{@host}", "NS", :there},
             {"_acme-challenge.#{@host}", "CNAME", :there},
             {@host, "CAA", :there},
             {@host, "CAA", :there},
             {"*.#{@host}", "CAA", :there}
           ]
  end

  test "says a record is missing when the name servers give none" do
    DNSZone.stub(Map.delete(DNSZone.made(), {"_acme-challenge.#{@host}", :cname}))

    assert state(run(), "_acme-challenge.#{@host}", "CNAME") == {:missing, []}
  end

  test "says what the name servers give in place of a value" do
    DNSZone.stub(%{DNSZone.made() | {@host, :a} => ["198.51.100.7"]})

    assert state(run(), @host, "A") == {:other, ["198.51.100.7"]}
  end

  test "says that a name is a CNAME, which can hold no other record" do
    DNSZone.stub(
      DNSZone.made()
      |> Map.delete({"*.#{@host}", :a})
      |> Map.put({"*.#{@host}", :cname}, ["lb.hosting.example"])
    )

    assert state(run(), "*.#{@host}", "A") == {:cname, ["lb.hosting.example"]}
  end

  test "says the NS record names another server when the delegation does" do
    DNSZone.stub(%{DNSZone.made() | {"_acme-dns.#{@host}", :ns} => ["ns.other.example"]})

    assert state(run(), "_acme-dns.#{@host}", "NS") == {:other, ["ns.other.example"]}
  end

  test "says which CAA record holds another account, and that the others are there" do
    other =
      {0, "issue",
       "letsencrypt.org; accounturi=https://acme-v02.api.letsencrypt.org/acme/acct/9; validationmethods=dns-01"}

    DNSZone.stub(%{DNSZone.made() | {@host, :caa} => [other, {0, "issuewild", ";"}]})

    result = run()

    assert Enum.filter(result.records, &(&1.name == @host and &1.type == "CAA"))
           |> Enum.map(&{&1.value, &1.state, &1.found}) == [
             {~s(0 issue "letsencrypt.org; accounturi=https://acme-v02.api.letsencrypt.org/acme/acct/1; validationmethods=dns-01"),
              :other,
              [
                ~s(0 issue "letsencrypt.org; accounturi=https://acme-v02.api.letsencrypt.org/acme/acct/9; validationmethods=dns-01")
              ]},
             {~s(0 issuewild ";"), :there, []}
           ]

    assert result.problems == []
  end

  test "reads an issuewild with an empty value as the one EHOS asks for" do
    DNSZone.stub(%{DNSZone.made() | {@host, :caa} => [@console_caa, {0, "issuewild", ""}]})

    assert state(run(), @host, "CAA") == {:there, []}
    assert run().problems == []
  end

  test "says another CAA record beside EHOS's is there" do
    DNSZone.stub(%{
      DNSZone.made()
      | {@host, :caa} => [
          @console_caa,
          {0, "issuewild", ";"},
          {0, "iodef", "mailto:it@client.example"}
        ]
    })

    assert run().problems == [
             %{kind: :caa, name: @host, found: [~s(0 iodef "mailto:it@client.example")]}
           ]
  end

  test "says an AAAA record at the host is there" do
    DNSZone.stub(Map.put(DNSZone.made(), {@host, :aaaa}, ["2001:db8::10"]))

    assert run().problems == [%{kind: :aaaa, name: @host, found: ["2001:db8::10"]}]
  end

  test "says edge.<host> has a record of its own" do
    DNSZone.stub(%{DNSZone.made() | {"edge.#{@host}", :a} => ["198.51.100.7"]})

    assert [%{kind: :edge, name: "edge.#{@host}", found: ["198.51.100.7" | _caa]}] =
             run().problems
  end

  test "checks nothing, and says why, when the name server gives no answer" do
    DNSZone.stub(DNSZone.made(), silent: true)

    result = run()

    assert result.error ==
             "No name server of client.example gave an answer, the last at 192.0.2.53: no answer (:timeout)."

    assert Enum.uniq(Enum.map(result.records, & &1.state)) == [:unchecked]
  end

  test "asks the host's own name servers when the zone above delegates it" do
    DNSZone.stub(Map.put(%{}, {@host, :ns}, ["ns2.dns.example"]), second: DNSZone.made())

    result = run()

    assert {result.zone, result.servers, result.error} == {@host, ["ns2.dns.example"], nil}
    assert Enum.uniq(Enum.map(result.records, & &1.state)) == [:there]
  end

  test "asks the zone's next name server when the first gives no answer" do
    DNSZone.stub(DNSZone.made(), second: DNSZone.made(), silent: "ns1.dns.example")

    result = run()

    assert result.error == "The name server ns1.dns.example gave no answer: no answer (:timeout)."
    assert Enum.uniq(Enum.map(result.records, & &1.state)) == [:there]
  end

  test "says a record is wrong when one of the zone's name servers gives it wrong" do
    DNSZone.stub(DNSZone.made(), second: %{DNSZone.made() | {@host, :a} => ["198.51.100.7"]})

    result = run()

    assert result.servers == ["ns1.dns.example", "ns2.dns.example"]
    assert state(result, @host, "A") == {:other, ["198.51.100.7"]}
    assert state(result, "*.#{@host}", "A") == {:there, []}
  end

  test "says an AAAA record at the wildcard is there" do
    DNSZone.stub(Map.put(DNSZone.made(), {"*.#{@host}", :aaaa}, ["2001:db8::10"]))

    assert run().problems == [%{kind: :aaaa, name: "*.#{@host}", found: ["2001:db8::10"]}]
  end

  test "says a name server gave no answer when reading its answer fails, and checks on" do
    DNSZone.stub(DNSZone.made(), second: DNSZone.made())
    mock_query_broken_at_second(DNSZone.answerer())

    result = run()

    assert result.error ==
             "The name server ns2.dns.example gave no answer: the answer could not be read."

    assert Enum.uniq(Enum.map(result.records, & &1.state)) == [:there]
  end

  test "says no zone holds a host of one label" do
    assert %{error: "No zone holds localhost."} =
             Check.run(Domain.records("localhost", DNSZone.values()), Ehos.DNSMock)
  end

  defp run, do: Check.run(Domain.records(@host, DNSZone.values()), Ehos.DNSMock)

  defp state(result, name, type) do
    record = Enum.find(result.records, &(&1.name == name and &1.type == type))
    {record.state, record.found}
  end

  defp mock_query_broken_at_second(answer) do
    stub(Ehos.DNSMock, :query, fn
      _name, _type, {192, 0, 2, 54} -> raise "a broken answer"
      name, type, server -> answer.(name, type, server)
    end)
  end
end
