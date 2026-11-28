defmodule Ehos.Applications.VersionsKept do
  @moduledoc """
  What each manifest version declares, kept once read: the hosts outside the installation it names
  (D-135) and the events it publishes and subscribes to (D-41). A version never changes, so the
  deployments' poller, which asks each pass for the hosts of every utility service with a service
  agreement, and the landscape and a promotion's reader check, which ask for the events of every
  version in force in an environment, decode a version's manifest only the first time.

  About 4096 entries are kept on a node, one for each version and what is kept of it, in at most
  about 64 MiB: past either, the table is emptied and filled again from what is asked next, and one
  read of more versions than that keeps none of them. A version's events are bounded by its
  manifest, at most 1 MiB, so the bytes bind before the count where manifests are large. The table is this process's; a read takes it directly, and reads
  every version itself while the table is not there, as in a Mix task, or goes while it reads.
  """

  use GenServer

  @most 4096
  @most_bytes 64 * 1024 * 1024

  @typedoc "What is kept of a version: its hosts, or its events."
  @type what :: :hosts | :events

  @doc "Starts the table. `name:` is the process's and the table's name, this module's unless given."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, name, name: name)
  end

  @doc """
  `what` of each version in `ids`: what is kept, and `read`'s for the others, which `read` gives
  as a map by id and which is kept from then on. `opts` takes `name:`, the table.
  """
  @spec kept(what(), [Ecto.UUID.t()], ([Ecto.UUID.t()] -> %{Ecto.UUID.t() => term()}), keyword()) ::
          %{Ecto.UUID.t() => term()}
  def kept(what, ids, read, opts \\ [])
      when what in [:hosts, :events] and is_list(ids) and is_function(read, 1) do
    table = Keyword.get(opts, :name, __MODULE__)

    if :ets.whereis(table) == :undefined,
      do: read_all(ids, read),
      else: from_table(table, what, ids, read)
  end

  defp read_all([], _read), do: %{}
  defp read_all(ids, read), do: read.(ids)

  defp from_table(table, what, ids, read) do
    case kept_in(table, what, ids) do
      :gone ->
        read_all(ids, read)

      kept ->
        read_now = read_all(Enum.reject(ids, &Map.has_key?(kept, &1)), read)
        keep(table, what, read_now)
        Map.merge(kept, read_now)
    end
  end

  defp kept_in(table, what, ids) do
    for id <- ids,
        [{_key, value}] <- [:ets.lookup(table, {what, id})],
        into: %{},
        do: {id, value}
  rescue
    # The table went, with its process, between the check and the read.
    ArgumentError -> :gone
  end

  defp keep(_table, _what, read_now)
       when map_size(read_now) == 0 or map_size(read_now) > @most,
       do: :ok

  defp keep(table, what, read_now) do
    if :ets.info(table, :size) + map_size(read_now) > @most or
         :ets.info(table, :memory) * :erlang.system_info(:wordsize) > @most_bytes,
       do: :ets.delete_all_objects(table)

    :ets.insert(table, for({id, value} <- read_now, do: {{what, id}, value}))
  rescue
    # The table went, with its process: nothing is kept.
    ArgumentError -> :ok
  end

  @impl true
  def init(name) do
    _table = :ets.new(name, [:named_table, :public, :set, read_concurrency: true])
    {:ok, name}
  end
end
