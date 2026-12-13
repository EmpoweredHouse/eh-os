defmodule Ehos.Environments.ShownStatus do
  @moduledoc """
  The state of an environment's object as the console's pages show it, read from the cluster at
  most once in 20 seconds on a node, whatever the number of pages that show it. The
  operator writes the state on its pass, every 30 seconds, so a read shared for 20 seconds shows
  what a read of each page would.

  A behaviour, so a page's test reads the cluster on each ask (`Ehos.Environments.ShownStatusMock`,
  D-160), and says what the cluster answers each time. The implementation is
  `Ehos.Environments.ShownStatusImpl`, chosen at compile time with
  `config :ehos, Ehos.Environments.ShownStatus, impl: …`.
  """

  @doc """
  What `read` answers for the environment `name`: the answer another page read in the last 20
  seconds, or `read`'s own, which pages that ask while it runs wait for. An error is not kept.
  """
  @callback read(name :: String.t(), read :: (-> answer)) :: answer when answer: term()

  @doc """
  Forgets what was read for `name`, so the next page that asks reads the cluster. A read already
  running keeps what it read, for its 20 seconds.
  """
  @callback forget(name :: String.t()) :: :ok

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation configured for this build."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Environments.ShownStatusImpl do
  @moduledoc """
  `Ehos.Environments.ShownStatus` in a Cachex cache on each governance node. `Cachex.fetch/3`
  runs one read for a name at a time, and the pages that ask while it runs get its answer.
  """

  @behaviour Ehos.Environments.ShownStatus

  import Cachex.Spec, only: [hook: 1]

  require Logger

  @cache __MODULE__
  # Shorter than the operator's pass, so a page that reads every 30 seconds sees each pass.
  @lifetime_ms 20_000
  # More than the environments of an installation; the oldest written goes first past it.
  @limit 2_000

  @doc "The cache, a child of the governance node."
  @spec child_spec(term()) :: Supervisor.child_spec()
  def child_spec(_arg) do
    Supervisor.child_spec(
      {Cachex, [@cache, [hooks: [hook(module: Cachex.Limit.Evented, args: {@limit, []})]]]},
      id: @cache
    )
  end

  @impl true
  def read(name, read) do
    case Cachex.fetch(@cache, name, fn _name -> kept(read.()) end) do
      {:ok, answer} ->
        answer

      {:commit, answer} ->
        answer

      {:ignore, answer} ->
        answer

      # A read that raised or exited, which Cachex catches: logged by its kind, not its term.
      {:error, reason} = failed ->
        Logger.error("A read of the state of the environment #{name} failed: #{kind(reason)}")
        failed
    end
  end

  @impl true
  def forget(name) do
    {:ok, _removed} = Cachex.del(@cache, name)
    :ok
  end

  defp kind(%Cachex.Error{}), do: "it raised"
  defp kind(_reason), do: "it ended without an answer"

  defp kept({:ok, _status} = answer), do: {:commit, answer, expire: @lifetime_ms}
  defp kept(error), do: {:ignore, error}
end
