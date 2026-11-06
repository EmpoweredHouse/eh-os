defmodule Ehos.DNSZone do
  @moduledoc """
  A company's zone, as `Ehos.DNSMock`'s `query/3` answers it, for the tests of the installation's
  domain (#1282): the zone `client.example`, served by `ns1.dns.example` at 192.0.2.53, whose
  records a test gives as `{name, type} => [data]`. The node's resolver finds the zone and its
  name server; the name server answers with no recursion.
  """

  @server {192, 0, 2, 53}

  @values %{
    address: "203.0.113.10",
    challenge: "4f2c._acme-dns.ehos.client.example",
    console_account: "https://acme-v02.api.letsencrypt.org/acme/acct/1",
    addresses_account: "https://acme-v02.api.letsencrypt.org/acme/acct/2"
  }

  @doc "The console's host of these tests."
  @spec host() :: String.t()
  def host, do: "ehos.client.example"

  @doc "The values the installer gives the chart for this host."
  @spec values() :: Ehos.Installation.Domain.values()
  def values, do: @values

  @doc """
  The seven records, each as the company made it, as `{name, type} => [data]`, with the wildcard
  answering at `edge.<host>` as at any name under the host.
  """
  @spec made() :: map()
  def made do
    %{
      {"ehos.client.example", :a} => ["203.0.113.10"],
      {"*.ehos.client.example", :a} => ["203.0.113.10"],
      {"edge.ehos.client.example", :a} => ["203.0.113.10"],
      {"_acme-dns.ehos.client.example", :ns} => ["ehos.client.example"],
      {"_acme-challenge.ehos.client.example", :cname} => ["4f2c._acme-dns.ehos.client.example"],
      {"ehos.client.example", :caa} => [
        {0, "issue",
         "letsencrypt.org; accounturi=https://acme-v02.api.letsencrypt.org/acme/acct/1; validationmethods=dns-01"},
        {0, "issuewild", ";"}
      ],
      {"*.ehos.client.example", :caa} => [
        {0, "issue",
         "letsencrypt.org; accounturi=https://acme-v02.api.letsencrypt.org/acme/acct/2; validationmethods=http-01"}
      ],
      {"edge.ehos.client.example", :caa} => [
        {0, "issue",
         "letsencrypt.org; accounturi=https://acme-v02.api.letsencrypt.org/acme/acct/2; validationmethods=http-01"}
      ]
    }
  end

  @doc """
  Stubs `Ehos.DNSMock.query/3` to answer from `records`. Options: `silent: true`, the name server
  gives no answer.
  """
  @spec stub(map(), keyword()) :: :ok
  def stub(records, opts \\ []) do
    silent? = Keyword.get(opts, :silent, false)

    Hammox.stub(Ehos.DNSMock, :query, fn name, type, server ->
      answer(records, name, type, server, silent?)
    end)

    :ok
  end

  # The node's resolver: the zone and its name server, and nothing under the host.
  defp answer(_records, "client.example", :soa, :recursive, _silent?),
    do: reply([%{name: "client.example", type: :soa, data: "ns1.dns.example"}])

  defp answer(_records, "client.example", :ns, :recursive, _silent?),
    do: reply([%{name: "client.example", type: :ns, data: "ns1.dns.example"}])

  defp answer(_records, "ns1.dns.example", :a, :recursive, _silent?),
    do: reply([%{name: "ns1.dns.example", type: :a, data: "192.0.2.53"}])

  defp answer(_records, _name, _type, :recursive, _silent?),
    do: {:ok, %{rcode: :nxdomain, answers: [], authority: []}}

  defp answer(_records, _name, _type, @server, true), do: {:error, "no answer (:timeout)"}

  # An NS record under the zone is a delegation: the name server gives it as a referral, in the
  # authority section.
  defp answer(records, name, :ns, @server, false) do
    found = for data <- Map.get(records, {name, :ns}, []), do: %{name: name, type: :ns, data: data}
    {:ok, %{rcode: :noerror, answers: [], authority: found}}
  end

  # A name that is a CNAME answers every question with the CNAME.
  defp answer(records, name, type, @server, false) do
    own = for data <- Map.get(records, {name, type}, []), do: %{name: name, type: type, data: data}

    cname =
      for data <- Map.get(records, {name, :cname}, []),
          type != :cname,
          do: %{name: name, type: :cname, data: data}

    reply(own ++ cname)
  end

  defp reply(answers), do: {:ok, %{rcode: :noerror, answers: answers, authority: []}}
end
