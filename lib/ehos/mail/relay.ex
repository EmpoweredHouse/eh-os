defmodule Ehos.Mail.Relay do
  @moduledoc """
  Whether a host an application names under `needs.egress` is the installation's mail relay
  (D-141): the same name, or a name that resolves, when EHOS checks the deployment, to one of the
  relay's addresses.

  A relay that admits the server by its address admits whatever leaves from it, so an application
  that reaches the relay sends as anyone in the company's domain, around its mail agreement
  (D-140). EHOS cannot prove a sender from the network: this marks the host in the deployment's
  review for the person who approves it, and refuses nothing. A name that resolves elsewhere now
  and to the relay later is not marked; a relay that requires a user, with which it proves EHOS
  itself, and no longer admits the server by its address closes that.
  """

  # A deployment's review waits for this at most once per name and record type.
  @lookup_timeout 1_000

  @typedoc "A host as a deployment's preview lists it, with whether it is the relay."
  @type marked :: %{host: String.t(), port: 1..65_535, mail_relay: boolean()}

  @doc """
  The hosts given, each with `mail_relay`: whether it is the relay EHOS sends through. None is
  where EHOS sends no mail.

  `opts` take `relay:`, the relay's host, and `lookup:`, a function of a name (a charlist) and a
  record type (`:a` or `:aaaa`) answering its addresses, for a test; otherwise the relay is the
  one `Ehos.Mailer` is configured with and names are resolved with `:inet_res`.
  """
  @spec mark([%{host: String.t(), port: 1..65_535}], keyword()) :: [marked()]
  def mark(hosts, opts \\ []) do
    lookup = Keyword.get_lazy(opts, :lookup, &lookup/0)

    case Keyword.get_lazy(opts, :relay, &relay/0) do
      nil ->
        Enum.map(hosts, &Map.put(&1, :mail_relay, false))

      relay ->
        relay = normal(relay)
        relay_addresses = addresses(relay, lookup)

        Enum.map(hosts, fn host ->
          name = normal(host.host)

          relay? =
            name == relay or
              not MapSet.disjoint?(relay_addresses, addresses(name, lookup))

          Map.put(host, :mail_relay, relay?)
        end)
    end
  end

  # The relay `Ehos.Mailer` sends through, where it sends over SMTP.
  defp relay, do: Application.get_env(:ehos, Ehos.Mailer, [])[:relay]

  defp lookup do
    Application.get_env(:ehos, __MODULE__, [])[:lookup] ||
      fn name, type -> :inet_res.lookup(name, :in, type, timeout: @lookup_timeout) end
  end

  defp normal(name), do: name |> String.downcase() |> String.trim_trailing(".")

  # Every address the name resolves to, IPv4 and IPv6; none when it resolves to nothing.
  defp addresses(name, lookup) do
    charlist = String.to_charlist(name)
    MapSet.new(lookup.(charlist, :a) ++ lookup.(charlist, :aaaa))
  end
end
