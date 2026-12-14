defmodule Ehos.Gateway.Tunnels do
  @moduledoc """
  The tunnels on this replica, and the places that bound them.

  The replica holds at most `max_tunnels` tunnels. Each place is a unique key of the registry,
  `{:place, n}` for `n` below the bound, so two processes never hold one place, and a process
  that ends gives its place back. An upgrade reserves a place with `reserve/3` before it asks the
  governance plane to resolve the tunnel, and marks it open with its session with `register/3`
  once it is resolved, before it connects to the instance; the same process is the tunnel's once
  Bandit has sent the `101`. A check lists the open tunnels and closes a session's; a place that
  is only reserved is neither.
  """

  @doc "The registry's child specification, under `name`, this module's unless given."
  @spec child_spec(keyword()) :: Supervisor.child_spec()
  def child_spec(opts) do
    Registry.child_spec(keys: :unique, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc """
  Reserves a place below `bound` for the tunnel `tunnel`, held by the calling process: `:ok`, or
  `:full` when every place is held, which a full replica answers without a look at each place.
  Otherwise it reads the held places once and tries the free ones from a random one, so upgrades
  that arrive together seldom ask for the same place.
  """
  @spec reserve(atom(), String.t(), pos_integer()) :: :ok | :full
  def reserve(registry, tunnel, bound) do
    if count(registry) < bound, do: free_place(registry, tunnel, bound), else: :full
  end

  defp free_place(registry, tunnel, bound) do
    held = MapSet.new(Registry.select(registry, [{{{:place, :"$1"}, :_, :_}, [], [:"$1"]}]))

    case Enum.reject(0..(bound - 1)//1, &(&1 in held)) do
      [] ->
        :full

      free ->
        {before, from} = Enum.split(free, :rand.uniform(length(free)) - 1)
        first_free(registry, tunnel, from ++ before)
    end
  end

  defp first_free(_registry, _tunnel, []), do: :full

  defp first_free(registry, tunnel, [place | others]) do
    case Registry.register(registry, {:place, place}, {tunnel, nil}) do
      {:ok, _owner} -> :ok
      {:error, {:already_registered, _holder}} -> first_free(registry, tunnel, others)
    end
  end

  @doc "Gives back the place the calling process reserved, if it holds one."
  @spec release(atom()) :: :ok
  def release(registry) do
    for place <- Registry.keys(registry, self()), do: Registry.unregister(registry, place)
    :ok
  end

  @doc """
  Marks the tunnel `tunnel`, whose place the calling process reserved, open as a tunnel of
  `session`.
  """
  @spec register(atom(), String.t(), String.t()) :: :ok
  def register(registry, tunnel, session) do
    [place] = Registry.keys(registry, self())

    {{^tunnel, ^session}, {^tunnel, nil}} =
      Registry.update_value(registry, place, fn {^tunnel, nil} -> {tunnel, session} end)

    :ok
  end

  @doc "How many places are held here: the tunnels open and those reserved."
  @spec count(atom()) :: non_neg_integer()
  def count(registry), do: Registry.count(registry)

  @doc "Each open tunnel, with its session."
  @spec open(atom()) :: [{String.t(), String.t()}]
  def open(registry),
    do:
      Registry.select(registry, [
        {{:_, :_, {:"$1", :"$2"}}, [{:is_binary, :"$2"}], [{{:"$1", :"$2"}}]}
      ])

  @doc "Tells every open tunnel of `session` here to close, its session having ended for `reason`."
  @spec end_session(atom(), String.t(), String.t()) :: :ok
  def end_session(registry, session, reason) do
    registry
    |> Registry.select([{{:_, :"$1", {:_, :"$2"}}, [{:==, :"$2", session}], [:"$1"]}])
    |> Enum.each(&send(&1, {:session_ended, reason}))
  end
end
