defmodule Ehos.Applications.EhosYaml.Database do
  @moduledoc """
  The database a workload needs, as EHOS reads it from `ehos.yaml` (D-51, D-54): its engine, the
  major version it asks for, if any, the command that migrates it, empty when none runs, and the
  command that seeds it in an ephemeral environment, empty when none does (D-98, `ehos.yaml/v4`).
  """

  @enforce_keys [:engine]
  defstruct [:engine, version: nil, migrate: [], seed: []]

  @type t :: %__MODULE__{
          engine: String.t(),
          version: String.t() | nil,
          migrate: [String.t()],
          seed: [String.t()]
        }
end
