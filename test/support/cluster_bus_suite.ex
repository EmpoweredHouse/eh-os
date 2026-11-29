defmodule Ehos.ClusterBusSuite do
  @moduledoc """
  The `EhosContract.Bus` that `test/cluster/bus_suite_test.exs` runs `EhosContract.Bus.Suite`
  through: `EhosBus`, the adapter of every application (#1995), between the suite and two bus
  proxies the operator runs, one for the application that publishes and one for the application
  that subscribes.

  The suite names each event and each consumer anew in every test, and a proxy approves only the
  names its configuration lists, with a durable consumer the operator made before for each one it
  hands out. So this adapter gives each name the suite uses the next free name of a pool the two
  deployments approve and grant, and each consumer of that name the next free one of the two
  engine consumers each pooled name is granted to; a handler sees the suite's own name again.
  Everything else, the batches, the polls, the acknowledgements and the errors, is `EhosBus`'s,
  unchanged.

  The pool and the two proxies' addresses are held by a process `start_link/1` starts, named
  `#{inspect(__MODULE__)}`, which the suite's tests share.
  """

  @behaviour EhosContract.Bus

  use Agent

  @publisher "bus-suite"
  @reader "bus-suite-reader"
  @names 16
  @slots ["a", "b"]
  # What the suite's payloads carry, approved for each pooled name.
  @fields ~w(n visit_id amount count open note lines)

  @doc "The application whose deployment publishes the pool."
  @spec publisher() :: String.t()
  def publisher, do: @publisher

  @doc "The application whose deployment is granted the pool."
  @spec reader() :: String.t()
  def reader, do: @reader

  @doc "The names the publisher's deployment publishes, each with the suite's fields."
  @spec publishes() :: [map()]
  def publishes, do: for(name <- pool(), do: %{"name" => name, "fields" => @fields})

  @doc "The names the reader's deployment is granted, each to both engine consumers."
  @spec subscribes() :: [map()]
  def subscribes, do: for(name <- pool(), do: %{"name" => name, "consumers" => consumers()})

  @doc "Each pooled name with each engine consumer granted it, as the reader's proxy holds them."
  @spec durables() :: [{String.t(), String.t()}]
  def durables, do: for(name <- pool(), consumer <- consumers(), do: {consumer, name})

  @doc """
  Starts the pool, with the addresses of the publisher's and the reader's proxies and `EhosBus`'s
  own options for both.
  """
  @spec start_link(keyword()) :: Agent.on_start()
  def start_link(opts) do
    Agent.start_link(
      fn ->
        %{
          publisher: Keyword.fetch!(opts, :publisher),
          reader: Keyword.fetch!(opts, :reader),
          bus: Keyword.get(opts, :bus, []),
          names: %{},
          consumers: %{}
        }
      end,
      name: __MODULE__
    )
  end

  @impl EhosContract.Bus
  def publish(_opts, messages) do
    {url, bus} = Agent.get(__MODULE__, &{&1.publisher, &1.bus})
    EhosBus.publish([url: url] ++ bus, Enum.map(messages, &%{&1 | name: pooled(&1.name)}))
  end

  @impl EhosContract.Bus
  def consumer(_opts, %{name: name, names: names, handler: handler}) do
    {url, bus} = Agent.get(__MODULE__, &{&1.reader, &1.bus})

    children =
      for suite_name <- names do
        pooled = pooled(suite_name)
        unpooled = fn message -> handler.(%{message | name: suite_name}) end

        consumer = %{name: granted(name, pooled), names: [pooled], handler: unpooled}
        Supervisor.child_spec(EhosBus.consumer([url: url] ++ bus, consumer), id: pooled)
      end

    %{
      id: {__MODULE__, name},
      start: {Supervisor, :start_link, [children, [strategy: :one_for_one]]},
      type: :supervisor
    }
  end

  defp pool, do: for(n <- 1..@names, do: "#{@publisher}.p#{n}.v1")
  defp consumers, do: for(slot <- @slots, do: "#{@reader}.#{slot}:inbox:pool")

  # The pooled name of the suite's `name`, the same each time it is asked.
  defp pooled(name) do
    Agent.get_and_update(__MODULE__, fn state ->
      case state.names do
        %{^name => pooled} ->
          {pooled, state}

        names ->
          pooled = Enum.at(pool(), map_size(names)) || raise "the suite used more than the pool"
          {pooled, put_in(state.names[name], pooled)}
      end
    end)
  end

  # The engine consumer granted `pooled` that the suite's consumer `name` polls as, the same each
  # time it starts again.
  defp granted(name, pooled) do
    Agent.get_and_update(__MODULE__, fn state ->
      taken = Map.get(state.consumers, pooled, %{})

      case taken do
        %{^name => consumer} ->
          {consumer, state}

        taken ->
          consumer =
            Enum.at(consumers(), map_size(taken)) || raise "a name had more than two consumers"

          {consumer, put_in(state.consumers[pooled], Map.put(taken, name, consumer))}
      end
    end)
  end
end
