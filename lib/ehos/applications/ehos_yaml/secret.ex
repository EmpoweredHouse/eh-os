defmodule Ehos.Applications.EhosYaml.Secret do
  @moduledoc """
  A secret a workload is given, as EHOS reads it from `ehos.yaml/v4` (D-99): its name, and the
  version it is pinned to, or nil for the newest (FM-25).
  """

  @enforce_keys [:name]
  defstruct [:name, version: nil]

  @type t :: %__MODULE__{name: String.t(), version: pos_integer() | nil}
end
