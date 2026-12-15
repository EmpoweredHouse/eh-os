defmodule Ehos.Operator.Nats.Floors do
  @moduledoc """
  How far each durable consumer had acknowledged its stream when this operator last read it, by
  environment (#2300). The room that a copy delivered again may take in a full stream counts on it
  for a consumer a pass did not read (D-218).

  The memory is this replica's, and of its term as the leader: a floor in it is of the consumer
  this replica read since it took the lease. A pass forgets a consumer's floor before it asks NATS
  to make the consumer, so neither a lost answer nor a pass stopped after it leaves the old floor;
  another replica, which may have made consumers again, leaves none either. A restart, or a new
  term, forgets every floor, and a pass that read in a term that has ended writes nothing into the
  next one: the room is then half the stream's free bytes until a pass reads the consumers.
  An environment deleted in a term is forgotten for the rest of it (`forget/2`), so that a pass
  that ran while it was deleted does not write its floors back; the uids of the environments
  deleted in a term are kept until it ends. A NATS restored from a backup while this replica leads
  can still have consumers that acknowledged less than it read. Without the process, as in a test that does not start it,
  nothing is remembered.
  """

  use Agent

  @typedoc "The process, or its name."
  @type server :: Agent.agent()

  @typedoc "How far each durable consumer had acknowledged its stream, by its name."
  @type floors :: %{String.t() => non_neg_integer()}

  @typedoc "The term of this replica as the leader that a pass read in, `nil` if none."
  @type term_of :: pid() | nil

  @doc """
  Starts the memory, named as `:name` in `opts` says (this module unless it says; none with `nil`). `:term` is the
  name of the process whose pid marks the term of this replica as the leader: bonny's operator
  supervisor, which it starts again on each term (`Ehos.Operator.Manager` unless it says).
  """
  @spec start_link(keyword()) :: Agent.on_start()
  def start_link(opts) do
    term = Keyword.get(opts, :term, Ehos.Operator.Manager)
    name = Keyword.get(opts, :name, __MODULE__)
    memory = fn -> %{term: term, of: nil, floors: %{}, gone: MapSet.new()} end
    Agent.start_link(memory, if(name, do: [name: name], else: []))
  end

  @doc "The floors remembered of the environment whose object has the uid `environment`."
  @spec read(server() | nil, String.t()) :: floors()
  def read(server, environment) do
    if running?(server),
      do: Agent.get(server, &Map.get(in_term(&1).floors, environment, %{})),
      else: %{}
  end

  @doc """
  The term a pass reads in, and the floors remembered in it of the environment whose object has
  the uid `environment`. The pass writes with `put/4`, in the same term.
  """
  @spec begin(server() | nil, String.t()) :: {term_of(), floors()}
  def begin(server, environment) do
    if running?(server),
      do:
        Agent.get_and_update(server, fn memory ->
          memory = in_term(memory)
          {{memory.of, Map.get(memory.floors, environment, %{})}, memory}
        end),
      else: {nil, %{}}
  end

  @doc """
  Remembers `floors` as the floors of the environment whose object has the uid `environment`, or
  forgets them when there are none, if the term `begin/2` gave the pass is still the term.
  """
  @spec put(server() | nil, String.t(), floors(), term_of()) :: :ok
  def put(server, environment, floors, term) do
    if running?(server),
      do: Agent.update(server, &written(in_term(&1), environment, floors, term)),
      else: :ok
  end

  defp written(%{of: term, gone: gone} = memory, environment, floors, term) do
    if MapSet.member?(gone, environment),
      do: memory,
      else: %{memory | floors: kept(memory, environment, floors)}
  end

  # Of a pass that read in a term that has ended.
  defp written(memory, _environment, _floors, _term), do: memory

  @doc """
  Forgets the floors of the environment whose object has the uid `environment`, which was deleted,
  and keeps out what a pass of this term writes of it after: a uid is never given again.
  """
  @spec forget(server() | nil, String.t()) :: :ok
  def forget(server, environment) do
    if running?(server),
      do:
        Agent.update(server, fn memory ->
          memory = in_term(memory)

          %{
            memory
            | floors: Map.delete(memory.floors, environment),
              gone: MapSet.put(memory.gone, environment)
          }
        end),
      else: :ok
  end

  @doc """
  Remembers `floors` as the floors of the environment whose object has the uid `environment`, or
  forgets them when there are none, in whatever term this is, unless the environment was deleted
  in it (`forget/2`).
  """
  @spec put(server() | nil, String.t(), floors()) :: :ok
  def put(server, environment, floors) do
    if running?(server),
      do:
        Agent.update(server, fn memory ->
          memory = in_term(memory)
          written(memory, environment, floors, memory.of)
        end),
      else: :ok
  end

  # A new term starts with nothing remembered.
  defp in_term(%{term: term, of: of} = memory) do
    case GenServer.whereis(term) do
      ^of -> memory
      now -> %{memory | of: now, floors: %{}, gone: MapSet.new()}
    end
  end

  defp kept(memory, environment, floors) when floors == %{},
    do: Map.delete(in_term(memory).floors, environment)

  defp kept(memory, environment, floors), do: Map.put(in_term(memory).floors, environment, floors)

  defp running?(nil), do: false
  defp running?(server), do: GenServer.whereis(server) != nil
end
