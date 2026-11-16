defmodule Ehos.Gateway.Tunnels do
  @moduledoc """
  The tunnels open on this replica: each tunnel's process is registered under the tunnel's
  identifier, with its session's, so a check can list them and close a session's.
  """

  @doc "The registry's child specification, under `name`, this module's unless given."
  @spec child_spec(keyword()) :: Supervisor.child_spec()
  def child_spec(opts) do
    Registry.child_spec(keys: :unique, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc "Registers the calling process as the tunnel `tunnel` of `session`."
  @spec register(atom(), String.t(), String.t()) :: :ok
  def register(registry \\ __MODULE__, tunnel, session) do
    {:ok, _owner} = Registry.register(registry, tunnel, session)
    :ok
  end

  @doc "How many tunnels are open here."
  @spec count(atom()) :: non_neg_integer()
  def count(registry \\ __MODULE__), do: Registry.count(registry)

  @doc "Each open tunnel, with its session."
  @spec open(atom()) :: [{String.t(), String.t()}]
  def open(registry \\ __MODULE__),
    do: Registry.select(registry, [{{:"$1", :_, :"$2"}, [], [{{:"$1", :"$2"}}]}])

  @doc "Tells every tunnel of `session` here to close, its session having ended for `reason`."
  @spec end_session(atom(), String.t(), String.t()) :: :ok
  def end_session(registry \\ __MODULE__, session, reason) do
    registry
    |> Registry.select([{{:_, :"$1", :"$2"}, [{:==, :"$2", session}], [:"$1"]}])
    |> Enum.each(&send(&1, {:session_ended, reason}))
  end
end
