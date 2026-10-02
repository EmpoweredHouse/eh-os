defmodule Ehos.Applications.EhosYaml.SignIn do
  @moduledoc """
  That a workload signs people in through EHOS, as `ehos.yaml/v2` declares it with `sign_in`
  (D-64, D-69): `applications` are the other applications its pages get credentials for, empty
  when it asks for its own application only.
  """

  @enforce_keys [:applications]
  defstruct [:applications]

  @type t :: %__MODULE__{applications: [String.t()]}
end
