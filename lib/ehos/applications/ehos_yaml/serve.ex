defmodule Ehos.Applications.EhosYaml.Serve do
  @moduledoc """
  An endpoint a workload listens on, as EHOS reads it from `ehos.yaml` (D-51, D-55). `public` is
  what the developer asks for, `false` when they said nothing; EHOS decides whether to expose it.
  """

  @enforce_keys [:name, :port, :public]
  defstruct [:name, :port, :public]

  @type t :: %__MODULE__{name: String.t(), port: 1024..65_535, public: boolean()}
end
