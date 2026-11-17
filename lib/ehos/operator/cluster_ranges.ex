defmodule Ehos.Operator.ClusterRanges do
  @moduledoc """
  Finds where a range a database outside the installation answers from overlaps the cluster's own
  addresses (D-170): its nodes', its pods' and its services'. The chart does not know them, so the
  operator reads them from the cluster each time it writes a check's result, and the check fails
  for a range that covers one: a rule to that range would reach into the cluster.

  It reads, from the objects the operator lists:

    * each node's pod ranges (`spec.podCIDRs`) and its addresses (`status.addresses`);
    * each pod's addresses (`status.podIPs`), which covers a network that gives pods addresses
      outside any node's pod range, as a cloud's own network does;
    * the cluster's service ranges, its `ServiceCIDR`s.

  Only IPv4 counts, as the chart takes IPv4 ranges alone.
  """

  import Bitwise

  @typedoc "A cluster's address range, as text, and what it is."
  @type owned :: {String.t(), String.t()}

  @doc """
  The cluster's own ranges, from its `nodes`, `pods` and `service_cidrs`, each with what it is.

      iex> node = %{"metadata" => %{"name" => "n1"}, "spec" => %{"podCIDRs" => ["10.42.0.0/24"]},
      ...>   "status" => %{"addresses" => [%{"type" => "InternalIP", "address" => "192.168.1.2"},
      ...>     %{"type" => "Hostname", "address" => "n1"}]}}
      iex> Ehos.Operator.ClusterRanges.owned([node], [], [%{"spec" => %{"cidrs" => ["10.43.0.0/16", "fd00::/108"]}}])
      [{"10.42.0.0/24", "the pods of the node n1"}, {"192.168.1.2/32", "the node n1"},
       {"10.43.0.0/16", "the cluster's services"}]
  """
  @spec owned([map()], [map()], [map()]) :: [owned()]
  def owned(nodes, pods, service_cidrs) do
    from_nodes = Enum.flat_map(nodes, &node_ranges/1)

    from_pods =
      for pod <- pods,
          %{"ip" => ip} <- List.wrap(get_in(pod, ["status", "podIPs"])),
          do: {ip <> "/32", "a pod in #{pod["metadata"]["namespace"]}"}

    from_services =
      for cidr_object <- service_cidrs,
          cidr <- List.wrap(get_in(cidr_object, ["spec", "cidrs"])),
          do: {cidr, "the cluster's services"}

    (from_nodes ++ from_pods ++ from_services)
    |> Enum.filter(fn {range, _what} -> match?({:ok, _}, parse(range)) end)
    |> Enum.uniq_by(fn {range, _what} -> range end)
  end

  defp node_ranges(%{"metadata" => %{"name" => name}} = node) do
    pod_ranges =
      for cidr <- List.wrap(get_in(node, ["spec", "podCIDRs"])),
          do: {cidr, "the pods of the node #{name}"}

    addresses =
      for %{"address" => address} <- List.wrap(get_in(node, ["status", "addresses"])),
          do: {address <> "/32", "the node #{name}"}

    pod_ranges ++ addresses
  end

  @doc """
  Each of `ranges` that overlaps one of `owned`, with the first it overlaps.

      iex> Ehos.Operator.ClusterRanges.overlaps(["10.42.0.0/20", "10.20.0.0/24"], [{"10.42.0.0/24", "the pods of the node n1"}])
      [{"10.42.0.0/20", "the pods of the node n1"}]
  """
  @spec overlaps([String.t()], [owned()]) :: [{String.t(), String.t()}]
  def overlaps(ranges, owned) do
    for range <- ranges,
        {:ok, listed} <- [parse(range)],
        {_owned, what} <- [Enum.find(owned, &overlap?(listed, elem(&1, 0)))],
        do: {range, what}
  end

  defp overlap?(listed, range) do
    case parse(range) do
      {:ok, other} -> overlap_networks?(listed, other)
      :error -> false
    end
  end

  # Two ranges overlap when the wider one's network holds the narrower one's first address.
  defp overlap_networks?({a, a_prefix}, {b, b_prefix}) do
    prefix = min(a_prefix, b_prefix)
    mask = bnot(bsl(1, 32 - prefix) - 1) &&& 0xFFFFFFFF
    (a &&& mask) == (b &&& mask)
  end

  defp parse(text) do
    with [address, prefix] <- String.split(text, "/"),
         {prefix, ""} when prefix in 0..32 <- Integer.parse(prefix),
         {:ok, {a, b, c, d}} <- :inet.parse_ipv4strict_address(String.to_charlist(address)) do
      {:ok, {(a <<< 24) + (b <<< 16) + (c <<< 8) + d, prefix}}
    else
      _other -> :error
    end
  end
end
