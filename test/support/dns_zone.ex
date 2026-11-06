defmodule Ehos.DNSZone do
  @moduledoc """
  A company's zone, as `Ehos.DNSMock`'s `query/3` answers it, for the tests of the installation's
  domain (#1282): the zone above the console's host, `client.example` for `ehos.client.example`,
  served by `ns1.dns.example` at 192.0.2.53, whose records a test gives as `{name, type} =>
  [data]`. The node's resolver finds the zone and its name server; the name server answers with no
  recursion.
  """

  @server {192, 0, 2, 53}

  @doc "The values the installer gives the chart for `host`."
  @spec values(String.t()) :: Ehos.Installation.Domain.values()
  def values(host \\ "ehos.client.example") do
    %{
      address: "203.0.113.10",
      challenge: "4f2c._acme-dns.#{host}",
      console_account: "https://acme-v02.api.letsencrypt.org/acme/acct/1",
      addresses_account: "https://acme-v02.api.letsencrypt.org/acme/acct/2"
    }
  end

  @doc """
  The seven records, each as the company made it, as `{name, type} => [data]`, with the wildcard
  answering at `edge.<host>` as at any name under the host.
  """
  @spec made(String.t()) :: map()
  def made(host \\ "ehos.client.example") do
    wildcard_caa = [
      {0, "issue",
       "letsencrypt.org; accounturi=https://acme-v02.api.letsencrypt.org/acme/acct/2; validationmethods=http-01"}
    ]

    %{
      {host, :a} => ["203.0.113.10"],
      {"*.#{host}", :a} => ["203.0.113.10"],
      {"edge.#{host}", :a} => ["203.0.113.10"],
      {"_acme-dns.#{host}", :ns} => [host],
      {"_acme-challenge.#{host}", :cname} => ["4f2c._acme-dns.#{host}"],
      {host, :caa} => [
        {0, "issue",
         "letsencrypt.org; accounturi=https://acme-v02.api.letsencrypt.org/acme/acct/1; validationmethods=dns-01"},
        {0, "issuewild", ";"}
      ],
      {"*.#{host}", :caa} => wildcard_caa,
      {"edge.#{host}", :caa} => wildcard_caa
    }
  end

  @doc """
  Stubs `Ehos.DNSMock.query/3` to answer from `records`, in the zone above `host`. Options:
  `silent: true`, the name server gives no answer; `host`, `ehos.client.example` unless given.
  """
  @spec stub(map(), keyword()) :: :ok
  def stub(records, opts \\ []) do
    silent? = Keyword.get(opts, :silent, false)

    [_label, zone] =
      opts |> Keyword.get(:host, "ehos.client.example") |> String.split(".", parts: 2)

    Hammox.stub(Ehos.DNSMock, :query, fn name, type, server ->
      answer({zone, records}, name, type, server, silent?)
    end)

    :ok
  end

  # The node's resolver: the zone and its name server, and nothing under the host.
  defp answer({zone, _records}, zone, :soa, :recursive, _silent?),
    do: reply([%{name: zone, type: :soa, data: "ns1.dns.example"}])

  defp answer({zone, _records}, zone, :ns, :recursive, _silent?),
    do: reply([%{name: zone, type: :ns, data: "ns1.dns.example"}])

  defp answer(_zone, "ns1.dns.example", :a, :recursive, _silent?),
    do: reply([%{name: "ns1.dns.example", type: :a, data: "192.0.2.53"}])

  defp answer(_zone, _name, _type, :recursive, _silent?),
    do: {:ok, %{rcode: :nxdomain, answers: [], authority: []}}

  defp answer(_zone, _name, _type, @server, true), do: {:error, "no answer (:timeout)"}

  # An NS record under the zone is a delegation: the name server gives it as a referral, in the
  # authority section.
  defp answer({_zone, records}, name, :ns, @server, false) do
    found =
      for data <- Map.get(records, {name, :ns}, []), do: %{name: name, type: :ns, data: data}

    {:ok, %{rcode: :noerror, answers: [], authority: found}}
  end

  # A name that is a CNAME answers every question with the CNAME.
  defp answer({_zone, records}, name, type, @server, false) do
    own =
      for data <- Map.get(records, {name, type}, []), do: %{name: name, type: type, data: data}

    cname =
      for data <- Map.get(records, {name, :cname}, []),
          type != :cname,
          do: %{name: name, type: :cname, data: data}

    reply(own ++ cname)
  end

  defp reply(answers), do: {:ok, %{rcode: :noerror, answers: answers, authority: []}}
end
