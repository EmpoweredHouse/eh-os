defmodule Ehos.Applications.EhosYaml.People do
  @moduledoc """
  What a workload asks of the company's people, as EHOS reads it from `ehos.yaml/v9` (D-259): whose
  people it lists, everyone in the company (`:company`) or only those with a role in it in its
  environment (`:application`), and whether it may also ask which capabilities of its own they hold
  (`:check`, or nil). Asking is not having: each part waits for a people manager to agree.
  """

  @enforce_keys [:list]
  defstruct [:list, :capabilities]

  @type t :: %__MODULE__{list: :company | :application, capabilities: :check | nil}
end
