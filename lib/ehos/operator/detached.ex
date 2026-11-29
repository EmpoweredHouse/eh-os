defmodule Ehos.Operator.Detached do
  @moduledoc """
  Runs a `:reconcile` pass in a task of its own, as the first step of the operator's pipeline, so
  that bonny's periodic list, which gives each pass 5 seconds and then kills its whole round, never
  cuts one short (D-173).

  The step starts the pass in a task under `Ehos.Operator.Passes`, and waits for it at most
  `:wait` milliseconds, below bonny's 5 seconds. A pass that ends in time is paced by bonny's list
  as before; a slower one goes on in its task, under its own calls' timeouts, and bonny's list
  moves to the next object. The task runs the whole pipeline for the pass, then publishes its
  events and runs what the pass registered to run after it, as bonny does for a pass. When
  `Ehos.Operator.Passes` is full, the pass is dropped until the next round.

  The task is linked to bonny's supervisor of the operator, registered under the operator's name,
  so a replica that loses its lease, or stops, stops its passes with it: only the leader writes. A
  pass with no such supervisor is not run.

  Every `:reconcile` pass is detached, those a watch event starts through
  `Ehos.Operator.OwnedController` and the one `Ehos.Operator.OneAtATime` runs again included. A
  watch event itself, and a periodic pass of a controller that does nothing on one (`:in_place`),
  run where they are.
  """

  @behaviour Pluggable

  require Logger

  alias Bonny.Axn

  @impl Pluggable
  def init(opts) do
    Keyword.validate!(opts,
      supervisor: Ehos.Operator.Passes,
      wait: 4_000,
      in_place: [Ehos.Operator.OwnedController]
    )
  end

  @impl Pluggable
  def call(%Axn{action: :reconcile, assigns: %{detached: true}} = axn, _opts), do: axn

  def call(%Axn{action: :reconcile, controller: {controller, _init}} = axn, opts) do
    if controller in opts[:in_place], do: axn, else: detached(axn, opts)
  end

  def call(axn, _opts), do: axn

  defp detached(axn, opts) do
    case Process.whereis(axn.operator) do
      nil -> Logger.warning("No leader's operator runs: #{name(axn)} is not passed over.")
      owner -> started(axn, owner, opts)
    end

    Pluggable.Token.halt(axn)
  end

  defp started(axn, owner, opts) do
    pass = %{axn | assigns: Map.put(axn.assigns, :detached, true)}

    case Task.Supervisor.start_child(opts[:supervisor], fn -> run(pass, owner) end) do
      {:ok, task} ->
        waited(task, opts[:wait])

      {:error, :max_children} ->
        Logger.warning(
          "Too many passes run at once: #{name(axn)} waits for the next periodic round."
        )
    end
  end

  # A pass that does not end in time goes on in its task; its result is its own.
  defp waited(task, wait) do
    monitor = Process.monitor(task)

    receive do
      {:DOWN, ^monitor, :process, ^task, _reason} -> :ok
    after
      wait -> Process.demonitor(monitor, [:flush])
    end
  end

  # Linked, the task stops with the operator's supervisor, and a supervisor gone already stops it
  # at once.
  defp run(%Axn{operator: operator} = axn, owner) do
    Process.link(owner)

    axn
    |> operator.call([])
    |> Axn.emit_events()
    |> Axn.run_after_processed()
  end

  defp name(%Axn{resource: resource}) do
    "#{resource["kind"]} #{resource["metadata"]["name"]}"
  end
end
