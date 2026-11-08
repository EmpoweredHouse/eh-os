defmodule Ehos.Domains.Check do
  @moduledoc """
  The DNS check of a mapped domain (D-155), at the authoritative name servers, never a caching
  resolver: it *agrees* when the domain is the record the console shows, a `CNAME` to
  `edge.<the console's host>`, whose `A` records are the server's address, and no name on the way
  has an `AAAA` record, which Let's Encrypt would try first; it *disagrees* on any other answer, a
  missing name included; it is *unknown* when a name server gave no answer or failed.

  The domain's name servers are those of the zone that holds it, and `edge.<host>`'s those of the
  zone that holds the console's host, each found as the check of the installation's records finds
  them (`Ehos.Installation.Domain.Check.name_servers/2`): inside the cluster, the resolver answers
  every name under the console's host with the ingress controller (D-62), so it is never asked.
  Every server must agree; one that disagrees decides, and one that gave no answer leaves the
  check unknown unless another disagrees.

  DNS is asked through `Ehos.DNS`, whose questions each end within seconds.
  """

  alias Ehos.Installation.Domain.Check, as: Records

  @typedoc "What a check says: the domain is the record to make, is not, or no answer said."
  @type outcome :: :agrees | :disagrees | :unknown

  @typedoc """
  Why a check does not agree:

    * `:apex` — the domain is a zone of its own, which can hold no `CNAME`;
    * `:missing` — the domain has no record;
    * `:other_target` — the domain is a `CNAME` to another name, in `found`;
    * `:not_cname` — the domain has records of its own in place of the `CNAME`, in `found`;
    * `:edge_address` — `edge.<host>` does not lead to the server's address alone; what it gives
      is in `found`;
    * `:aaaa` — a name on the way has an `AAAA` record, in `found`;
    * `:no_answer` — a name server gave no answer, with `error`.
  """
  @type reason ::
          :apex | :missing | :other_target | :not_cname | :edge_address | :aaaa | :no_answer

  @typedoc "A check: its outcome, why when it does not agree, what was found, and an error."
  @type t :: %{
          outcome: outcome(),
          reason: reason() | nil,
          found: [String.t()],
          error: String.t() | nil
        }

  @typedoc """
  The console's host and the name servers of the zone that holds it, as `edge/2` finds them once
  for many checks, or why they were not found.
  """
  @type edge ::
          {String.t(),
           {:ok, String.t(), [{String.t(), :inet.ip4_address()}]} | {:no_answer, String.t()}}

  @doc "The console's host `host` and the name servers that hold `edge.<host>`, found with `dns`."
  @spec edge(String.t(), module()) :: edge()
  def edge(host, dns), do: {host, servers(dns, host, [])}

  @doc """
  Checks `name`, under the allowed domain `within` (`nil` when it is under none now), against `edge`, which `edge/2` gave, and the
  server's IPv4 address `address`, with `dns`.
  """
  @spec run(String.t(), String.t() | nil, edge(), String.t(), module()) :: t()
  def run(name, within, {host, edge_servers}, address, dns) do
    edge = "edge.#{host}"

    with {:ok, zone, servers} <- servers(dns, name, within: within),
         :ok <- not_apex(zone, name),
         :ok <- at_servers(servers, &domain(dns, name, edge, &1)),
         {:ok, _zone, servers} <- edge_servers do
      servers
      |> at_servers(&edge_answer(dns, edge, address, &1))
      |> outcome()
    else
      result -> outcome(result)
    end
  end

  # A person waits for the answer while they map a domain, and `ehosctl` with them: each DNS
  # question has its own limit, but a deep name asks many in turn.
  @apex_deadline :timer.seconds(10)

  @doc """
  Whether `name`, under the allowed domain `within`, is a zone's apex, as far as DNS answers:
  `:unknown` when it does not, or not within `deadline:` milliseconds (10 seconds unless given).
  """
  @spec apex(String.t(), String.t(), module(), keyword()) :: boolean() | :unknown
  def apex(name, within, dns, opts \\ []) do
    task = Task.async(fn -> servers(dns, name, within: within) end)

    case Task.yield(task, Keyword.get(opts, :deadline, @apex_deadline)) || Task.shutdown(task) do
      {:ok, {:ok, ^name, _servers}} -> true
      {:ok, {:ok, _zone, _servers}} -> false
      _no_answer -> :unknown
    end
  end

  defp servers(dns, name, opts) do
    case Records.name_servers(dns, name, opts) do
      {:ok, zone, servers} -> {:ok, zone, servers}
      {:error, reason} -> {:no_answer, reason}
    end
  end

  defp not_apex(name, name), do: {:disagrees, :apex, []}
  defp not_apex(_zone, _name), do: :ok

  # Every server's answer: the first that disagrees decides, then the first that gave none.
  defp at_servers(servers, ask) do
    results = Records.at_once(servers, ask)

    Enum.find(results, fn result -> match?({:disagrees, _reason, _found}, result) end) ||
      Enum.find(results, :ok, &(&1 != :ok))
  end

  defp domain(dns, name, edge, {server, address}) do
    with {:ok, cname} <- asked(dns, name, :cname, address, server),
         {:ok, a} <- asked(dns, name, :a, address, server),
         do: domain_state(owned(cname, name, :cname), owned(a, name, :a), edge)
  end

  defp domain_state([edge], _a, edge), do: :ok
  defp domain_state([], [], _edge), do: {:disagrees, :missing, []}
  defp domain_state([], own, _edge), do: {:disagrees, :not_cname, own}
  defp domain_state(targets, _a, _edge), do: {:disagrees, :other_target, targets}

  defp edge_answer(dns, edge, address, {server, ip}) do
    with {:ok, a} <- asked(dns, edge, :a, ip, server),
         {:ok, aaaa} <- asked(dns, edge, :aaaa, ip, server),
         do: edge_state(owned(a, edge, :a), owned(aaaa, edge, :aaaa), address)
  end

  defp edge_state([address], [], address), do: :ok
  defp edge_state(_a, [_ | _] = aaaa, _address), do: {:disagrees, :aaaa, aaaa}
  defp edge_state(found, [], _address), do: {:disagrees, :edge_address, found}

  defp asked(dns, name, type, address, server) do
    case dns.query(name, type, address) |> Records.answered() do
      {:ok, reply} -> {:ok, reply}
      {:error, reason} -> {:no_answer, "The name server #{server} gave no answer: #{reason}."}
    end
  end

  defp owned(reply, name, type), do: reply |> Records.owned(name, type) |> Enum.uniq()

  defp outcome(:ok), do: %{outcome: :agrees, reason: nil, found: [], error: nil}

  defp outcome({:disagrees, reason, found}),
    do: %{outcome: :disagrees, reason: reason, found: found, error: nil}

  defp outcome({:no_answer, error}),
    do: %{outcome: :unknown, reason: :no_answer, found: [], error: error}

  # A task that ended without an answer, as `at_once/2` gives it.
  defp outcome({:error, error}) when is_binary(error),
    do: %{outcome: :unknown, reason: :no_answer, found: [], error: error}
end
