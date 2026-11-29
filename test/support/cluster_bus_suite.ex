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

  The pool and the port forwards to the two proxies are held by a process `start_link/1` starts,
  named `#{inspect(__MODULE__)}`, which the suite's tests share. It starts a forward again when
  kubectl exits, as when a connection to the pod is lost, and ends both when it stops.
  """

  @behaviour EhosContract.Bus

  use GenServer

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
  Starts the pool, with the namespace and the Services of the publisher's and the reader's proxies,
  their port, the cluster case's `port_forward/4` and `stop_port_forward/1` as `:forward` and
  `:stop`, and `EhosBus`'s own options for both.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "The address of the `:publisher`'s or the `:reader`'s proxy, through its port forward."
  @spec url(:publisher | :reader) :: String.t()
  def url(side), do: __MODULE__ |> GenServer.call({:url, side}) |> elem(0)

  @impl GenServer
  def init(opts) do
    Process.flag(:trap_exit, true)
    targets = Map.new([:publisher, :reader], &{&1, Keyword.fetch!(opts, &1)})
    namespace = Keyword.fetch!(opts, :namespace)
    port = Keyword.fetch!(opts, :port)

    state = %{
      namespace: namespace,
      port: port,
      targets: targets,
      start_forward: Keyword.fetch!(opts, :forward),
      stop_forward: Keyword.fetch!(opts, :stop),
      forwards: %{},
      urls: %{},
      bus: Keyword.get(opts, :bus, []),
      names: %{},
      consumers: %{}
    }

    {:ok, Enum.reduce(Map.keys(targets), state, &forward/2)}
  end

  @impl GenServer
  def handle_call({:url, side}, _from, state), do: {:reply, {state.urls[side], state.bus}, state}

  def handle_call({:pooled, name}, _from, state) do
    case state.names do
      %{^name => pooled} ->
        {:reply, pooled, state}

      names ->
        pooled = Enum.at(pool(), map_size(names)) || raise "the suite used more than the pool"
        {:reply, pooled, put_in(state.names[name], pooled)}
    end
  end

  def handle_call({:granted, name, pooled}, _from, state) do
    taken = Map.get(state.consumers, pooled, %{})

    case taken do
      %{^name => consumer} ->
        {:reply, consumer, state}

      taken ->
        consumer =
          Enum.at(consumers(), map_size(taken)) || raise "a name had more than two consumers"

        {:reply, consumer, put_in(state.consumers[pooled], Map.put(taken, name, consumer))}
    end
  end

  # Again on the same local port, so the address the consumers already hold still reaches it.
  @impl GenServer
  def handle_info({port, {:exit_status, _status}}, state) do
    case Enum.find(state.forwards, fn {_side, {forwarded, _os_pid}} -> forwarded == port end) do
      {side, _forward} -> {:noreply, forward(side, state)}
      nil -> {:noreply, state}
    end
  end

  def handle_info(_message, state), do: {:noreply, state}

  @impl GenServer
  def terminate(_reason, state), do: Enum.each(Map.values(state.forwards), state.stop_forward)

  defp forward(side, state) do
    target = "service/#{Map.fetch!(state.targets, side)}"
    local_port = with "http://localhost:" <> port <- state.urls[side], do: String.to_integer(port)

    {forward, local_port} =
      state.start_forward.(state.namespace, target, state.port, local_port || 0)

    %{
      state
      | forwards: Map.put(state.forwards, side, forward),
        urls: Map.put(state.urls, side, "http://localhost:#{local_port}")
    }
  end

  @impl EhosContract.Bus
  def publish(_opts, messages) do
    {url, bus} = GenServer.call(__MODULE__, {:url, :publisher})
    EhosBus.publish([url: url] ++ bus, Enum.map(messages, &%{&1 | name: pooled(&1.name)}))
  end

  @impl EhosContract.Bus
  def consumer(_opts, %{name: name, names: names, handler: handler}) do
    {url, bus} = GenServer.call(__MODULE__, {:url, :reader})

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
  defp pooled(name), do: GenServer.call(__MODULE__, {:pooled, name})

  # The engine consumer granted `pooled` that the suite's consumer `name` polls as, the same each
  # time it starts again.
  defp granted(name, pooled), do: GenServer.call(__MODULE__, {:granted, name, pooled})
end
