defmodule Ehos.Dev.ReferenceUsage.Sampler do
  @moduledoc """
  Samples a k3d node every few seconds while the scenario of `Ehos.Dev.ReferenceUsage` runs: the
  cgroups of the node, of its k3s and of every pod (`Ehos.Dev.ReferenceUsage.Cgroup`), and the pods
  by UID (`Ehos.Dev.ReferenceUsage.Pods`), each sample tagged with the phase the scenario is in.

  It reads only files and the API's list of pods: it never runs anything in a pod. A sample that
  cannot be read is left out and counted, so one slow `docker exec` does not end the run.
  """

  alias Ehos.Dev.ReferenceUsage.Cgroup
  alias Ehos.Dev.ReferenceUsage.Pods
  alias Ehos.Dev.ReferenceUsage.Report

  @enforce_keys [:task]
  defstruct @enforce_keys

  @typedoc "A sampler that runs."
  @type t :: %__MODULE__{task: Task.t()}

  @doc """
  Starts sampling the node container `container` of the cluster `context`, in the phase `phase`.

  Options: `:runner`, an `EhosPlatform.CommandRunner`; `:clock`, an `EhosPlatform.Clock`;
  `:interval`, the milliseconds between two samples, 5 000 by default; `:timeout`, the milliseconds
  a sample may take before it is missed, 30 000 by default.
  """
  @spec start(String.t(), String.t(), String.t(), keyword()) :: t()
  def start(container, context, phase, opts) do
    runner = Keyword.fetch!(opts, :runner)
    clock = Keyword.fetch!(opts, :clock)
    interval = Keyword.get(opts, :interval, 5_000)
    timeout = Keyword.get(opts, :timeout, 30_000)

    config = %{
      runner: runner,
      clock: clock,
      container: container,
      context: context,
      timeout: timeout
    }

    %__MODULE__{
      task: Task.async(fn -> loop(config, interval, phase, [], 0) end)
    }
  end

  @doc "Whether the sampler still runs."
  @spec running?(t()) :: boolean()
  def running?(%__MODULE__{task: task}), do: Process.alive?(task.pid)

  @doc "Tags every later sample with the phase `phase`."
  @spec phase(t(), String.t()) :: :ok
  def phase(%__MODULE__{task: task}, phase) do
    send(task.pid, {:phase, phase})
    :ok
  end

  @doc """
  Takes a last sample, stops, and returns the samples, oldest first, and how many could not be
  read.
  """
  @spec stop(t()) :: {[Report.sample()], non_neg_integer()}
  def stop(%__MODULE__{task: task}) do
    send(task.pid, :stop)
    Task.await(task, 120_000)
  end

  defp loop(config, interval, phase, samples, missed) do
    {phase, stop?} = mailbox(phase)
    {samples, missed} = take(config, phase, samples, missed)

    if stop? do
      {Enum.reverse(samples), missed}
    else
      :ok = config.clock.sleep(interval)
      loop(config, interval, phase, samples, missed)
    end
  end

  # The newest phase sent, and whether `stop/1` was called.
  defp mailbox(phase) do
    receive do
      {:phase, next} -> mailbox(next)
      :stop -> {phase, true}
    after
      0 -> {phase, false}
    end
  end

  # A sample that takes longer than `config.timeout` is missed, rather than holding the next one:
  # `docker exec` and `kubectl` have no time limit of their own.
  # The program of a sample that is killed so is not: a `docker exec` that hangs stays, once for
  # each sample missed, until the cluster is deleted.
  defp take(config, phase, samples, missed) do
    at = config.clock.utc_now()

    reading =
      Task.async(fn ->
        with {:ok, readings} <- Cgroup.read(config.runner, config.container),
             {:ok, pods} <- Pods.list(config.runner, config.context),
             do: {:ok, %{at: at, phase: phase, readings: readings, pods: pods}}
      end)

    case Task.yield(reading, config.timeout) || Task.shutdown(reading, :brutal_kill) do
      {:ok, {:ok, sample}} -> {[sample | samples], missed}
      _missed -> {samples, missed + 1}
    end
  end
end
