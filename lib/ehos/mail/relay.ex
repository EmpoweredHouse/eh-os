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
        # The relay is its name, every alias it leads through and every address it answers from.
        relay_known = resolved |> Map.fetch!(relay) |> MapSet.put(relay)

        Enum.map(hosts, fn host ->
          name = normal(host.host)
          known = resolved |> Map.fetch!(name) |> MapSet.put(name)
          Map.put(host, :mail_relay, not MapSet.disjoint?(relay_known, known))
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

  # Every address each name resolves to, IPv4 and IPv6, and every alias on the way, as a name:
  # every name's two lookups at once, so the whole takes about one lookup's time; nothing for a
  # name that resolves to nothing or not in time. A name given as an address is that address.
  defp resolve(names, lookup) do
    names = Enum.uniq(names)
    named = Enum.reject(names, &match?({:ok, _}, parse(&1)))
    queries = for name <- named, type <- [:a, :aaaa], do: {name, type}

    resolved =
      Map.new(names, fn name ->
        case parse(name) do
          {:ok, address} -> {name, MapSet.new([address])}
          _not_an_address -> {name, MapSet.new()}
        end
      end)

    queries
    |> Task.async_stream(
      fn {name, type} -> {name, lookup.(String.to_charlist(name), type)} end,
      max_concurrency: max(length(queries), 1),
      timeout: @lookup_timeout + 500,
      on_timeout: :kill_task,
      ordered: false
    )
    |> Enum.reduce(resolved, fn
      {:ok, {name, answers}}, resolved ->
        Map.update!(
          resolved,
          name,
          &Enum.into(Enum.map(answers, fn answer -> known(answer) end), &1)
        )

      {:exit, _reason}, resolved ->
        resolved
    end)
  end

  defp parse(name), do: name |> String.to_charlist() |> :inet.parse_address()

  defp known(address) when is_tuple(address), do: address
  defp known(alias_name), do: alias_name |> to_string() |> normal()
end
