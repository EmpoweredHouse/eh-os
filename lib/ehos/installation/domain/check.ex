defmodule Ehos.Installation.Domain.Check do
  @moduledoc """
  The check of the company's DNS records at the authoritative name servers of the zone that holds
  the console's host (D-158, D-162): each record's state, and what else is there that must not be.
  It asks the questions ehos-tools' installer asks (`EhosPlatform.DomainRecords.check/2`), so both
  see the same answers, and gives a state for each record where the installer gives a sentence.

  The zone above the host, and the addresses of its name servers, are found through the node's
  resolver, which answers names outside the console's host as any resolver does. Whether the host
  is a zone of its own is asked of that zone's own name servers: inside the cluster, the resolver
  answers every name under the host with the ingress controller (D-62), so it is never asked one.

  DNS is asked through `Ehos.DNS`.
  """

  alias Ehos.Installation.Domain

  @typedoc """
  A record's state at the name servers:

    * `:there` — every name server that answered gives the record with its value, and no other;
    * `:missing` — a name server gives no record of its type at its name;
    * `:other` — a name server gives another value, in `found`;
    * `:cname` — the name is a `CNAME`, to `found`, which can hold no other record;
    * `:unchecked` — no name server answered.
  """
  @type state :: :there | :missing | :other | :cname | :unchecked

  @typedoc "A record, with its state and what the name servers gave in its place."
  @type record_state :: %{
          name: String.t(),
          type: String.t(),
          value: String.t(),
          state: state(),
          found: [String.t()]
        }

  @typedoc """
  What is there that must not be:

    * `:aaaa` — an `AAAA` record at the host or the wildcard; the server answers on IPv4 alone;
    * `:caa` — another `CAA` record beside EHOS's at a name, which Let's Encrypt would follow too;
    * `:edge` — a record of its own at `edge.<host>`, which the wildcard must answer (D-155).
  """
  @type problem :: %{kind: :aaaa | :caa | :edge, name: String.t(), found: [String.t()]}

  @typedoc """
  A check: the zone, the name servers asked, each record's state, the problems, and `error`, a
  sentence, when the name servers could not be found or one gave no answer.
  """
  @type t :: %{
          zone: String.t() | nil,
          servers: [String.t()],
          error: String.t() | nil,
          records: [record_state()],
          problems: [problem()]
        }

  @doc "Checks `records`, the first of which is at the console's host, with `dns`."
  @spec run([Domain.dns_record()], module()) :: t()
  def run([%{name: host} | _rest] = records, dns) do
    case name_servers(dns, host) do
      {:ok, zone, servers} -> checked(zone, servers, records, dns, host)
      {:error, reason} -> not_checked(records, reason)
    end
  end

  defp not_checked(records, reason) do
    %{
      zone: nil,
      servers: [],
      error: reason,
      records: Enum.map(records, &Map.merge(&1, %{state: :unchecked, found: []})),
      problems: []
    }
  end

  # The name servers are asked at once, each question to each at once: a check takes about as long
  # as its slowest question, which `Ehos.DNS` bounds.
  defp checked(zone, servers, records, dns, host) do
    results = at_once(servers, &at_server(dns, records, host, &1))
    answered = for {:ok, result} <- results, do: result
    errors = for {:error, error} <- results, do: error

    %{
      zone: zone,
      servers: Enum.map(servers, &elem(&1, 0)) |> Enum.uniq(),
      error: List.first(errors),
      records: Enum.with_index(records, &merged(&1, &2, answered)),
      problems: answered |> Enum.flat_map(& &1.problems) |> Enum.uniq()
    }
  end

  # A record is as the first name server that gives it wrong says: every server must give it.
  defp merged(record, _index, []), do: Map.merge(record, %{state: :unchecked, found: []})

  defp merged(_record, index, answered) do
    states = Enum.map(answered, &Enum.at(&1.records, index))
    Enum.find(states, hd(states), &(&1.state != :there))
  end

  @doc """
  The zone that holds `host`, and the name and IPv4 address of each of its name servers, at most
  eight, found through the node's resolver: the closest zone above with an `SOA` record, or `host`
  itself when that zone delegates it. A mapped domain's check asks the same (`Ehos.Domains.Check`).

  With `within:`, a domain `host` is under, the zone is looked for at that domain and the names
  between it and `host` first, eight asked at once, closest first; only when none of them is a
  zone, as when the domain is a name inside its zone, are the zones above it asked, one at a time.
  Without it, or with `nil`, the zones above `host` are asked one at a time.
  """
  @spec name_servers(module(), String.t(), keyword()) ::
          {:ok, String.t(), [{String.t(), :inet.ip4_address()}]} | {:error, String.t()}
  def name_servers(dns, host, opts \\ []) do
    with {:ok, parent} <- parent(host),
         {:ok, above} <- zone_of(dns, parent, Keyword.get(opts, :within)),
         {:ok, above_servers} <- addressed(dns, above, ns_names(dns, above)) do
      delegated(dns, host, above, above_servers)
    end
  end

  defp parent(host) do
    case String.split(host, ".", parts: 2) do
      [_label, parent] -> {:ok, parent}
      [_top] -> none(host)
    end
  end

  defp none(name), do: {:error, "No zone holds #{name}."}

  defp zone_of(dns, name, nil), do: zone(dns, name)

  # The closest of `name` and the names above it, up to `within`, with an SOA record of its own:
  # asked eight at once, closest first, so a name of many labels sends no burst of questions. An
  # allowed domain need not be a zone: when none of them is, the zones above are walked.
  @zone_questions_at_once 8

  defp zone_of(dns, name, within) do
    name
    |> up_to(within)
    |> Enum.chunk_every(@zone_questions_at_once)
    |> Enum.find_value(&zone_in(dns, &1)) || zone_above_all(dns, name, within)
  end

  defp zone_above_all(dns, name, within) do
    top = name |> up_to(within) |> List.last()

    case parent(top) do
      {:ok, above} -> zone(dns, above)
      {:error, _none} -> none(name)
    end
  end

  defp zone_in(dns, candidates) do
    replies = at_once(candidates, &(dns.query(&1, :soa, :recursive) |> answered()))

    candidates
    |> Enum.zip(replies)
    |> Enum.find_value(fn
      {candidate, {:ok, %{answers: answers}}} ->
        if Enum.any?(answers, &match?(%{type: :soa, name: ^candidate}, &1)), do: {:ok, candidate}

      {candidate, {:error, reason}} ->
        {:error, "The name servers of #{candidate} could not be found: #{reason}."}
    end)
  end

  # `name` and each name above it, closest first, up to `within`; `name` alone when it is not under
  # `within`.
  defp up_to(name, within) do
    labels = String.split(name, ".")
    floor = length(String.split(within, "."))

    if name == within or String.ends_with?(name, "." <> within),
      do: for(n <- length(labels)..floor//-1, do: labels |> Enum.take(-n) |> Enum.join(".")),
      else: [name]
  end

  # The closest name at or above `name` with an SOA record of its own, through the resolver.
  defp zone(dns, name) do
    case dns.query(name, :soa, :recursive) |> answered() do
      {:ok, %{answers: answers}} -> zone_or_above(dns, name, answers)
      {:error, reason} -> {:error, "The name servers of #{name} could not be found: #{reason}."}
    end
  end

  defp zone_or_above(dns, name, answers) do
    if Enum.any?(answers, &match?(%{type: :soa, name: ^name}, &1)),
      do: {:ok, name},
      else: zone_above(dns, name)
  end

  defp zone_above(dns, name) do
    with {:ok, up} <- parent(name), do: zone(dns, up)
  end

  defp ns_names(dns, zone) do
    case dns.query(zone, :ns, :recursive) |> answered() do
      {:ok, %{answers: answers}} -> for %{type: :ns, name: ^zone, data: name} <- answers, do: name
      {:error, _reason} -> []
    end
  end

  defp addressed(_dns, zone, []), do: {:error, "The zone #{zone} has no name servers."}

  # At most so many name servers are asked, the first by name: a zone gives a handful.
  @most_servers 8

  defp addressed(dns, zone, names) do
    found =
      names
      |> Enum.take(@most_servers)
      |> at_once(&addresses(dns, &1))
      |> Enum.concat()
      |> Enum.take(@most_servers)

    case found do
      [] -> {:error, "No name server of the zone #{zone} has an IPv4 address."}
      servers -> {:ok, servers}
    end
  end

  defp addresses(dns, name_server) do
    case dns.query(name_server, :a, :recursive) |> answered() do
      {:ok, %{answers: answers}} ->
        for %{type: :a, data: address} <- answers,
            {:ok, ip} <- [:inet.parse_ipv4strict_address(String.to_charlist(address))],
            do: {name_server, ip}

      {:error, _reason} ->
        []
    end
  end

  # The zone above says whether it delegates the host: a referral, or an answer when its servers
  # serve the host's zone too.
  # The zone's name servers are asked at once, and the first that answers says.
  defp delegated(dns, host, above, above_servers) do
    replies =
      at_once(above_servers, fn {_name, address} ->
        dns.query(host, :ns, address) |> answered()
      end)

    case Enum.find(replies, &match?({:ok, _reply}, &1)) do
      {:ok, reply} ->
        reply
        |> delegation_names(host)
        |> zone_of_host(dns, host, above, above_servers)

      nil ->
        {_name, address} = List.last(above_servers)
        {:error, reason} = List.last(replies)

        {:error,
         "No name server of #{above} gave an answer, the last at #{:inet.ntoa(address)}: #{reason}."}
    end
  end

  defp delegation_names(reply, host),
    do:
      Enum.uniq(
        for %{type: :ns, name: ^host, data: name} <- reply.answers ++ reply.authority, do: name
      )

  defp zone_of_host([], _dns, _host, above, above_servers), do: {:ok, above, above_servers}

  defp zone_of_host(names, dns, host, _above, _above_servers) do
    with {:ok, servers} <- addressed(dns, host, names), do: {:ok, host, servers}
  end

  defp at_server(dns, records, host, {server_name, address}) do
    questions =
      Enum.uniq(for record <- records, do: {record.name, query_type(record.type)}) ++
        [{host, :aaaa}, {"*.#{host}", :aaaa}, {"edge.#{host}", :a}, {"edge.#{host}", :caa}]

    replies =
      at_once(questions, fn {name, type} -> dns.query(name, type, address) |> answered() end)

    answers =
      case Enum.find(replies, &match?({:error, _reason}, &1)) do
        nil -> questions |> Enum.zip(Enum.map(replies, &elem(&1, 1))) |> Map.new()
        error -> error
      end

    case answers do
      {:error, reason} ->
        {:error, "The name server #{server_name} gave no answer: #{reason}."}

      %{} ->
        {:ok,
         %{
           records: Enum.map(records, &state(answers, records, &1)),
           problems:
             other_caa(answers, records) ++
               aaaa(answers, host) ++ aaaa(answers, "*.#{host}") ++ edge(answers, host)
         }}
    end
  end

  defp query_type("A"), do: :a
  defp query_type("NS"), do: :ns
  defp query_type("CNAME"), do: :cname
  defp query_type("CAA"), do: :caa

  defp state(answers, records, record) do
    {state, found} =
      case record.type do
        "NS" -> delegation(answers, record)
        "CAA" -> authority(answers, records, record)
        type -> single(answers, record, query_type(type))
      end

    Map.merge(record, %{state: state, found: found})
  end

  # One record of `type` at the name, with the record's value, and no other.
  defp single(answers, record, type) do
    expected = trim(record.value)

    case values(answers, record.name, type) do
      [] when type != :cname -> cname_or_missing(answers, record, type)
      [] -> {:missing, []}
      [^expected] -> {:there, []}
      found -> {:other, found}
    end
  end

  # A name that is a CNAME can hold no other record: it is replaced, not added to.
  defp cname_or_missing(answers, record, type) do
    case values(answers, record.name, :cname, type) do
      [] -> {:missing, []}
      targets -> {:cname, targets}
    end
  end

  # An `NS` record the zone delegates by: a referral, in the authority section, or an answer when
  # the zone's server serves the child zone too.
  defp delegation(answers, record) do
    reply = Map.fetch!(answers, {record.name, :ns})
    expected = trim(record.value)

    found =
      Enum.uniq(
        for %{type: :ns, name: name, data: data} <- reply.answers ++ reply.authority,
            name == record.name,
            do: data
      )

    case found do
      [] -> {:missing, []}
      [^expected] -> {:there, []}
      found -> {:other, found}
    end
  end

  # A CAA record is there when the name has it; one with the same tag in its place is another
  # value, paired in the order the records come, so two records of one tag pair with two found.
  defp authority(answers, records, record) do
    found = answers |> values(record.name, :caa) |> Enum.sort()
    expected = caa_value(record.value)

    if expected in Enum.map(found, &normal_caa/1),
      do: {:there, []},
      else: in_place(found, records, record.name, expected)
  end

  defp in_place(found, records, name, {_flags, tag, _value} = expected) do
    absent = Enum.filter(absent(found, records, name), &(elem(&1, 1) == tag))
    others = Enum.filter(unmatched(found, records, name), &(elem(normal_caa(&1), 1) == tag))

    case Enum.at(others, Enum.find_index(absent, &(&1 == expected))) do
      nil -> {:missing, []}
      other -> {:other, [show_caa(other)]}
    end
  end

  defp expected_at(records, name),
    do: for(%{type: "CAA", name: ^name} = record <- records, do: caa_value(record.value))

  defp absent(found, records, name) do
    normal = Enum.map(found, &normal_caa/1)
    Enum.reject(expected_at(records, name), &(&1 in normal))
  end

  defp unmatched(found, records, name) do
    expected = expected_at(records, name)
    Enum.reject(found, &(normal_caa(&1) in expected))
  end

  # The CAA records at a name that are EHOS's by neither value nor tag: none takes their place, so
  # each is one Let's Encrypt would follow beside EHOS's.
  defp other_caa(answers, records) do
    for name <- records |> Enum.filter(&(&1.type == "CAA")) |> Enum.map(& &1.name) |> Enum.uniq(),
        found = answers |> values(name, :caa) |> Enum.sort(),
        left = extra(found, records, name),
        left != [],
        do: %{kind: :caa, name: name, found: Enum.map(left, &show_caa/1)}
  end

  defp extra(found, records, name) do
    absent = absent(found, records, name)

    Enum.reduce(absent, unmatched(found, records, name), fn {_flags, tag, _value}, left ->
      case Enum.find(left, &(elem(normal_caa(&1), 1) == tag)) do
        nil -> left
        other -> List.delete(left, other)
      end
    end)
  end

  defp aaaa(answers, name) do
    case values(answers, name, :aaaa) do
      [] -> []
      found -> [%{kind: :aaaa, name: name, found: found}]
    end
  end

  # edge.<host> must be answered by the wildcard: its A and CAA records what the wildcard serves.
  defp edge(answers, host) do
    edge = "edge.#{host}"
    a = Enum.sort(values(answers, edge, :a))
    caa = Enum.sort(values(answers, edge, :caa))

    if a == Enum.sort(values(answers, "*.#{host}", :a)) and
         caa == Enum.sort(values(answers, "*.#{host}", :caa)),
       do: [],
       else: [%{kind: :edge, name: edge, found: a ++ Enum.map(caa, &show_caa/1)}]
  end

  # The records of `type` that `name` itself owns: a CNAME there brings its target's along.
  defp values(answers, name, type, asked \\ nil),
    do: answers |> Map.fetch!({name, asked || type}) |> owned(name, type)

  @doc """
  The data of the records of `type` in `reply` that `name` itself owns: a CNAME at `name` brings
  its target's records along, and they are left out. A mapped domain's check reads replies the
  same way.
  """
  @spec owned(Ehos.DNS.reply(), String.t(), atom()) :: [term()]
  def owned(reply, name, type),
    do: for(%{type: ^type, name: ^name, data: data} <- reply.answers, do: data)

  @doc """
  A reply that says what the zone holds: one with no error, or one saying the name is not there.
  A server that refused or failed did not say, and its reply is an error with why.
  """
  @spec answered({:ok, Ehos.DNS.reply()} | {:error, String.t()}) ::
          {:ok, Ehos.DNS.reply()} | {:error, String.t()}
  def answered({:ok, %{rcode: rcode}} = reply) when rcode in [:noerror, :nxdomain], do: reply
  def answered({:ok, %{rcode: rcode}}), do: {:error, "it answered #{rcode}"}
  def answered({:error, _reason} = error), do: error

  defp trim(value), do: value |> String.trim_trailing(".") |> String.downcase()

  # `0 issue "a; b"` as the three fields DNS holds, with no space around `;` or `=`.
  defp caa_value(value) do
    [flags, tag, quoted] = String.split(value, " ", parts: 3)
    normal_caa({String.to_integer(flags), tag, String.trim(quoted, "\"")})
  end

  # RFC 8659: an `issuewild` with no authority, `;` or `""`, forbids every wildcard.
  defp normal_caa({flags, tag, value}) do
    tag = String.downcase(tag)
    value = value |> String.replace(~r/\s*([;=])\s*/, "\\1") |> String.trim()
    {flags, tag, if(tag == "issuewild" and value == "", do: ";", else: value)}
  end

  defp show_caa({flags, tag, value}), do: ~s(#{flags} #{tag} "#{value}")

  @doc """
  Each item's result of `fun`, in order, the items run at once; one that does not end in time, or
  that fails, is `{:error, reason}`, a server that gave no answer, so a check never stops halfway.
  `Ehos.DNS` bounds each question, so the time bound is only a backstop.
  """
  @spec at_once([item], (item -> result)) :: [result | {:error, String.t()}]
        when item: term(), result: term()
  def at_once(items, fun) do
    items
    |> Task.async_stream(&contained(fun, &1),
      max_concurrency: max(length(items), 1),
      timeout: 30_000,
      on_timeout: :kill_task
    )
    |> Enum.map(fn
      {:ok, result} -> result
      {:exit, _reason} -> {:error, "no answer in time"}
    end)
  end

  defp contained(fun, item) do
    fun.(item)
  catch
    _kind, _reason -> {:error, "the answer could not be read"}
  end
end
