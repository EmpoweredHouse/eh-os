defmodule Ehos.RoleBindings.Expirer do
  @moduledoc """
  Removes role bindings whose end has passed (D-203): every `interval` milliseconds,
  `Ehos.RoleBindings.expire_ended/1`, each removal recorded as `role_binding.expire` and made by
  the governance plane itself. A role binding past its end grants nothing before it is removed
  (`Ehos.Authority.unended/0`): the removal keeps the list of role bindings to what holds.

  One runs on each governance node, and none is special: the removal decides under D-47's lock,
  so two nodes remove a role binding once. While no governance node runs, nothing is removed.

  It takes its `interval` (one minute) as a start option, as `Ehos.Builds.Expirer` does.
  """

  use GenServer

  alias Ehos.Audit
  alias Ehos.RoleBindings

  @defaults [interval: :timer.minutes(1)]

  @doc "Starts the expirer. `opts` may give another `interval` and `name`."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc "One pass, as the expirer makes it every interval. Returns the role bindings it removed."
  @spec pass() :: [Ehos.Authority.RoleBinding.t()]
  def pass do
    # #1593: while an upgrade rolls out past this release, the newer one decides what expires.
    if Audit.upgrade_in_progress?(), do: [], else: removed()
  end

  defp removed do
    {:ok, removed} = RoleBindings.expire_ended(Ehos.Clock.current().utc_now())
    removed
  end

  @impl true
  def init(opts) do
    opts = Keyword.merge(@defaults, opts)
    {:ok, schedule(opts)}
  end

  @impl true
  def handle_info(:pass, opts) do
    _removed = pass()
    {:noreply, schedule(opts)}
  end

  defp schedule(opts) do
    _timer = Process.send_after(self(), :pass, Keyword.fetch!(opts, :interval))
    opts
  end
end
