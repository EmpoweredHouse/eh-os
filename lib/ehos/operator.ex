defmodule Ehos.Operator do
  @moduledoc """
  The operator role: the supervision tree that turns EHOS's cluster objects into Kubernetes
  resources (D-23, D-26).

  It holds no database connection and serves no HTTP. It shares nothing with the governance plane
  but the definitions of the cluster objects, and it may not call into the rest of EHOS: the
  boundary below makes that a compile error. Its controllers arrive with the cluster API in Stage 3,
  step 5; until then the tree starts empty, which is enough to prove the role starts alone.
  """

  use Boundary, top_level?: true, deps: []
  use Supervisor

  @doc "Starts the operator's supervision tree."
  @spec start_link(keyword()) :: Supervisor.on_start()
  def start_link(opts) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    Supervisor.init([], strategy: :one_for_one)
  end
end
