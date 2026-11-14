defmodule Ehos.Keeper do
  @moduledoc """
  Starts the keeper role: on every pod of each managed data instance, it ends the connections of
  database sessions past their end, and drops what an ended session's role owns (D-171). It
  reaches each pod through the instance's headless Service (D-178).

  It holds no access to the cluster's API, no connection to EHOS's database and no listener. It
  needs nothing else of EHOS running: a session ends at its time with the governance plane, the
  operator and OpenBao stopped.

  The tree runs one `Ehos.Keeper.Instance` per instance that `config :ehos, Ehos.Keeper` names:

    * `settings:` — what `Ehos.Keeper.Settings.from_env/1` read from the chart's variables;
    * `settings_error:` — why those variables were refused, which stops the keeper from starting;
    * `instances: false` — no instance at all, in tests that only need the tree.
  """

  use Boundary, top_level?: true, deps: [], exports: [Settings, Instance, Pods, Postgres]
  use Supervisor

  alias Ehos.Keeper.{Instance, Settings}

  @doc "Starts the keeper's supervision tree."
  @spec start_link(keyword()) :: Supervisor.on_start()
  def start_link(opts) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    :ehos
    |> Application.get_env(__MODULE__, [])
    |> children()
    |> Supervisor.init(strategy: :one_for_one)
  end

  @doc """
  The processes the tree starts for `config`, the keyword list described above: one
  `Ehos.Keeper.Instance` per instance, each with its own name. A node whose settings were refused
  when the configuration was read does not start, and says why.
  """
  @spec children(keyword()) :: [Supervisor.child_spec()]
  def children(config) do
    if Keyword.get(config, :instances, true) do
      if message = config[:settings_error], do: raise("cannot start the keeper: #{message}")

      %Settings{} = settings = Keyword.fetch!(config, :settings)

      for instance <- settings.instances do
        Supervisor.child_spec(
          {Instance, instance: instance, settings: settings, name: Instance.name(instance)},
          id: {Instance, instance}
        )
      end
    else
      []
    end
  end
end
