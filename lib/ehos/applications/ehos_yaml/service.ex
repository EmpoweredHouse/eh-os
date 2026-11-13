defmodule Ehos.Applications.EhosYaml.Service do
  @moduledoc """
  A utility service a workload calls, as EHOS reads it from `needs.services` of `ehos.yaml/v8`
  (D-175): its name, which is the `application` of the service's own file.
  """

  @enforce_keys [:name]
  defstruct [:name]

  @type t :: %__MODULE__{name: String.t()}

  @doc "What the workload asks for, in words: the services' names, sorted, as a list a person reads."
  @spec asked([t()]) :: String.t()
  def asked(services), do: services |> Enum.map(& &1.name) |> Enum.sort() |> Enum.join(", ")
end
