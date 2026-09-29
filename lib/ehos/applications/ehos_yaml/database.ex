defmodule Ehos.Applications.EhosYaml.Database do
  @moduledoc """
  The database a workload needs, as EHOS reads it from `ehos.yaml` (D-51, D-54): its engine, the
  major version it asks for, if any, and the command that migrates it, empty when none runs.
  """

  @enforce_keys [:engine]
  defstruct [:engine, version: nil, migrate: []]

  @type t :: %__MODULE__{engine: String.t(), version: String.t() | nil, migrate: [String.t()]}
end
