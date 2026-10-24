defmodule Ehos.Mail.Relay do
  @moduledoc """
  Whether a host an application names under `needs.egress` is the installation's mail relay
  (D-141): the same name, a name whose aliases (CNAME) lead to it, or a name that resolves, when
  the review is made, to one of the relay's addresses.

  A relay that admits the server by its address admits whatever leaves from it, so an application
  that reaches the relay sends as anyone in the company's domain, around its mail agreement
  (D-140). EHOS cannot prove a sender from the network: this marks the host in the deployment's
  review for the person who approves it, and refuses nothing. A name that resolves elsewhere now
  and to the relay later is not marked; a relay that requires a user, with which it proves EHOS
  itself, and no longer admits the server by its address closes that.
  """

  # Each name's lookups run at once, and none takes longer than this in all, its retries included:
  # the names are the application author's, and a name whose servers drop queries must not hold
  # the review. A name not answered in time counts as resolving to nothing.
  @lookup_timeout 1_500

  @typedoc "A host as a deployment's preview lists it, with whether it is the relay."
  @type marked :: %{host: String.t(), port: 1..65_535, mail_relay: boolean()}

  @doc """
  The hosts given, each with `mail_relay`: whether it is the relay EHOS sends through. None is
  where EHOS sends no mail.

  `opts` take `relay:`, the relay's host, and `lookup:`, a function of a name (a charlist) and a
  record type (`:a` or `:aaaa`) answering what the answer holds, addresses and the names of the
  aliases on the way (charlists), for a test; otherwise the relay is the one `Ehos.Mailer` is
  configured with and names are resolved with `:inet_res`.

  `mail_relay: false` says the host was not found to be the relay, not that it cannot reach it: a
  name not answered in time is not marked.
  """
  @spec mark([%{host: String.t(), port: 1..65_535}], keyword()) :: [marked()]
  def mark(hosts, opts \\ []) do
    lookup = Keyword.get_lazy(opts, :lookup, &lookup/0)

    case Keyword.get_lazy(opts, :relay, &relay/0) do
      nil ->
        Enum.map(hosts, &Map.put(&1, :mail_relay, false))

      relay ->
        relay = normal(relay)
        names = hosts |> Enum.map(&normal(&1.host)) |> Enum.uniq()
        resolved = resolve([relay | names], lookup)
        relay_addresses = resolved |> Map.fetch!(relay) |> MapSet.filter(&is_tuple/1)

        Enum.map(hosts, fn host ->
          name = normal(host.host)
          answers = Map.fetch!(resolved, name)

          relay? =
            name == relay or MapSet.member?(answers, relay) or
              not MapSet.disjoint?(relay_addresses, answers)

          Map.put(host, :mail_relay, relay?)
        end)
    end
  end

  # The relay `Ehos.Mailer` sends through, where it sends over SMTP.
  defp relay, do: Application.get_env(:ehos, Ehos.Mailer, [])[:relay]

  defp lookup do
    Application.get_env(:ehos, __MODULE__, [])[:lookup] || (&answers/2)
  end

  # What a name's answer holds: its addresses, and the names its aliases lead through.
  defp answers(name, type) do
    case :inet_res.resolve(name, :in, type, [], @lookup_timeout) do
      {:ok, message} ->
        for record <- :inet_dns.msg(message, :anlist),
            :inet_dns.rr(record, :type) in [type, :cname],
            do: :inet_dns.rr(record, :data)

      {:error, _reason} ->
        []
    end
  end

  defp normal(name), do: name |> String.downcase() |> String.trim_trailing(".")

  # Every address each name resolves to, IPv4 and IPv6, and every alias on the way, as a name, the
  # names at once; nothing for a name that resolves to nothing or not in time. A relay given as an
  # address is that address.
  defp resolve(names, lookup) do
    names
    |> Enum.uniq()
    |> Task.async_stream(&{&1, addresses(&1, lookup)},
      timeout: 2 * @lookup_timeout + 500,
      on_timeout: :kill_task,
      ordered: false
    )
    |> Enum.reduce(Map.new(names, &{&1, MapSet.new()}), fn
      {:ok, {name, addresses}}, resolved -> Map.put(resolved, name, addresses)
      {:exit, _reason}, resolved -> resolved
    end)
  end

  defp addresses(name, lookup) do
    charlist = String.to_charlist(name)

    case :inet.parse_address(charlist) do
      {:ok, address} ->
        MapSet.new([address])

      {:error, _} ->
        (lookup.(charlist, :a) ++ lookup.(charlist, :aaaa))
        |> MapSet.new(fn
          address when is_tuple(address) -> address
          alias_name -> alias_name |> to_string() |> normal()
        end)
    end
  end
end
