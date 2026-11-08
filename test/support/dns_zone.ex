defmodule Ehos.DNSZone do
  @moduledoc """
  A company's zone, as `Ehos.DNSMock`'s `query/3` answers it, for the tests of the installation's
  domain (#1282): the zone above the console's host, `client.example` for `ehos.client.example`,
  served by `ns1.dns.example` at 192.0.2.53, whose records a test gives as `{name, type} =>
  [data]`. The node's resolver finds the zone and its name server; the name server answers with no
  recursion.
  """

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
  Stubs `Ehos.DNSMock.query/3` to answer from `records`, in the zone above `host`, served by
  `ns1.dns.example` (192.0.2.53). Options:

    * `host`, `ehos.client.example` unless given;
    * `second`, the records `ns2.dns.example` (192.0.2.54) serves, a second name server of the
      zone; none unless given;
    * `silent`, `true` when no name server answers, or the name of the one that does not;
    * `zones`, more zones its name servers serve, such as a mapped domain's (#1371); none unless
      given.
  """
  @spec stub(map(), keyword()) :: :ok
  def stub(records, opts \\ []) do
    [_label, zone] =
      opts |> Keyword.get(:host, "ehos.client.example") |> String.split(".", parts: 2)

    zones = [zone | Keyword.get(opts, :zones, [])]

    servers =
      [{"ns1.dns.example", {192, 0, 2, 53}, records}] ++
        case Keyword.fetch(opts, :second) do
          {:ok, second} -> [{"ns2.dns.example", {192, 0, 2, 54}, second}]
          :error -> []
        end

    silent = Keyword.get(opts, :silent, false)

    answerer = fn name, type, server -> answer(zones, servers, silent, name, type, server) end
    Process.put({__MODULE__, :answerer}, answerer)
    Hammox.stub(Ehos.DNSMock, :query, answerer)

    :ok
  end

  @doc "The function the last `stub/2` of this process answers with, for a test that wraps it."
  @spec answerer() :: (String.t(), atom(), term() -> term())
  def answerer, do: Process.get({__MODULE__, :answerer})

  # The node's resolver: the zones and their name servers, and nothing under the host.
  defp answer(zones, servers, _silent, name, type, :recursive),
    do: resolved(name in zones, servers, name, type)

  defp answer(_zones, servers, silent, name, type, ip) do
    {server, ^ip, records} = List.keyfind(servers, ip, 1)

    if silent in [true, server],
      do: {:error, "no answer (:timeout)"},
      else: served(records, name, type)
  end

  defp resolved(true, _servers, zone, :soa),
    do: reply([%{name: zone, type: :soa, data: "ns1.dns.example"}])

  defp resolved(true, servers, zone, :ns),
    do: reply(for {name, _ip, _records} <- servers, do: %{name: zone, type: :ns, data: name})

  defp resolved(_zone?, servers, name, :a) when name in ["ns1.dns.example", "ns2.dns.example"],
    do:
      reply(
        for {^name, ip, _records} <- servers,
            do: %{name: name, type: :a, data: ip |> :inet.ntoa() |> to_string()}
      )

  defp resolved(_zone?, _servers, _name, _type),
    do: {:ok, %{rcode: :nxdomain, answers: [], authority: []}}

  # An NS record under the zone is a delegation: the name server gives it as a referral, in the
  # authority section.
  defp served(records, name, :ns) do
    found =
      for data <- Map.get(records, {name, :ns}, []), do: %{name: name, type: :ns, data: data}

    {:ok, %{rcode: :noerror, answers: [], authority: found}}
  end

  # A name that is a CNAME answers every question with the CNAME.
  defp served(records, name, type) do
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
