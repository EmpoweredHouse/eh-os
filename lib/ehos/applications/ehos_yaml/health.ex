defmodule Ehos.Applications.EhosYaml.Health do
  @moduledoc """
  Where EHOS probes a workload, as it reads it from `ehos.yaml` (D-51): the port, never exposed,
  and the HTTP paths that say it is ready and that it is alive.
  """

  @enforce_keys [:port, :ready, :live]
  defstruct [:port, :ready, :live]

  @type t :: %__MODULE__{port: 1024..65_535, ready: String.t(), live: String.t()}
end
