defmodule Ehos.Applications.EhosYaml.Compute do
  @moduledoc """
  The CPU and memory a workload asks for, as EHOS reads them from `ehos.yaml/v7` (D-143), each as
  the file writes it, a Kubernetes quantity, or nil when the file leaves it out. `cpu` becomes its
  containers' request, with no CPU limit; `memory` both their request and their limit. A key left
  out takes the environment's `LimitRange` default, as every container did before v7.
  """

  defstruct [:cpu, :memory]

  @type t :: %__MODULE__{cpu: String.t() | nil, memory: String.t() | nil}

  @doc """
  The keys the workload names, with string keys, as `ehos.yaml` and an `EhosDeployment`'s spec
  write them; a key it leaves out is left out.

      iex> Ehos.Applications.EhosYaml.Compute.to_map(%Ehos.Applications.EhosYaml.Compute{memory: "1Gi"})
      %{"memory" => "1Gi"}
  """
  @spec to_map(t()) :: %{optional(String.t()) => String.t()}
  def to_map(%__MODULE__{cpu: cpu, memory: memory}) do
    for {key, value} <- [{"cpu", cpu}, {"memory", memory}],
        value != nil,
        into: %{},
        do: {key, value}
  end

  @doc """
  What the workload asks for, as the console says it: each key it names, the default for the one
  it leaves out, and, when it names memory, that this is also the most each container may use.
  The check page and the deploy page say it alike.
  """
  @spec asked(t()) :: String.t()
  def asked(%__MODULE__{cpu: cpu, memory: memory}) do
    cpu_said = if cpu, do: "#{cpu} of CPU", else: "the environment's default CPU"

    memory_said =
      if memory,
        do: "#{memory} of memory, which is also the most each may use",
        else: "the environment's default memory"

    "ask for #{cpu_said} and #{memory_said}"
  end
end
