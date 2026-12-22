defmodule Ehos.Ei.InFlight do
  @moduledoc """
  The requests one recipient holds open on a replica of the `ei` role: at most 4, so one
  recipient's slow reads leave the others room. A request past the bound is not served.

  A `Registry` with duplicate keys counts them, one entry for each request under the recipient's
  id, which the governance plane named, and drops a request's entry when it ends, or when its
  connection's process does.
  """

  @limit 4

  @doc "The registry `name`, for the role's supervision tree."
  @spec child_spec(atom()) :: Supervisor.child_spec()
  def child_spec(name),
    do: Supervisor.child_spec({Registry, keys: :duplicate, name: name}, id: name)

  @doc "How many requests one recipient may hold open on a replica."
  @spec limit() :: pos_integer()
  def limit, do: @limit

  @doc """
  Runs `fun` as one of `recipient`'s requests open in `registry`, and answers what it answers, or
  `:busy`, without running it, when the recipient already holds #{@limit} open.
  """
  @spec hold(atom(), String.t(), (-> result)) :: result | :busy when result: term()
  def hold(registry, recipient, fun) do
    {:ok, _owner} = Registry.register(registry, recipient, nil)

    try do
      # Two requests that register at once may both count the other, and both be refused.
      if length(Registry.lookup(registry, recipient)) > @limit, do: :busy, else: fun.()
    after
      Registry.unregister(registry, recipient)
    end
  end
end
