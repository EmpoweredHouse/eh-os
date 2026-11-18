defmodule Ehos.Applications.HostsKept do
  @moduledoc """
  The hosts outside the installation that each manifest version names (D-135), kept once read. A
  version never changes, so the deployments' poller, which asks each pass for the hosts of every
  utility service with a service agreement, decodes a version's manifest only the first time.

  About 4096 versions are kept on a node: past that, the table is emptied and filled again from
  what is asked next, and one read of more versions than that keeps none of them. The table is
  this process's; a read takes it directly, and reads every version itself while the table is not
  there, as in a Mix task, or goes while it reads.
  """

  use GenServer

  @most 4096

  @doc "Starts the table. `name:` is the process's and the table's name, this module's unless given."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, name, name: name)
  end

  @doc """
  The hosts of each version in `ids`: those kept, and `read`'s for the others, which `read` gives
  as a map by id and which are kept from then on. `opts` takes `name:`, the table.
  """
  @spec hosts([Ecto.UUID.t()], ([Ecto.UUID.t()] -> %{Ecto.UUID.t() => [String.t()]}), keyword()) ::
          %{Ecto.UUID.t() => [String.t()]}
  def hosts(ids, read, opts \\ []) when is_list(ids) and is_function(read, 1) do
    table = Keyword.get(opts, :name, __MODULE__)

    if :ets.whereis(table) == :undefined, do: read_all(ids, read), else: kept(table, ids, read)
  end

  defp read_all([], _read), do: %{}
  defp read_all(ids, read), do: read.(ids)

  defp kept(table, ids, read) do
    kept = for id <- ids, [{^id, hosts}] <- [:ets.lookup(table, id)], into: %{}, do: {id, hosts}
    read_now = read_all(Enum.reject(ids, &Map.has_key?(kept, &1)), read)
    keep(table, read_now)
    Map.merge(kept, read_now)
  rescue
    # The table went, with its process, between the check and the read.
    ArgumentError -> read_all(ids, read)
  end

  defp keep(_table, read_now) when map_size(read_now) == 0 or map_size(read_now) > @most, do: :ok

  defp keep(table, read_now) do
    if :ets.info(table, :size) + map_size(read_now) > @most, do: :ets.delete_all_objects(table)
    :ets.insert(table, Map.to_list(read_now))
  end

  @impl true
  def init(name) do
    _table = :ets.new(name, [:named_table, :public, :set, read_concurrency: true])
    {:ok, name}
  end
end
