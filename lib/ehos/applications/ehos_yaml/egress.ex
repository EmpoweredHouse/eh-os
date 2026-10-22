defmodule Ehos.Applications.EhosYaml.Egress do
  @moduledoc """
  A host outside the installation a workload reaches, as EHOS reads it from `ehos.yaml/v5`
  (D-135): its DNS name, and the port it is reached on over TLS, 443 when the file gives none.
  """

  @enforce_keys [:host, :port]
  defstruct [:host, :port]

  @type t :: %__MODULE__{host: String.t(), port: 1..65_535}

  @doc "The port a host is reached on when the file gives none, the schema's default."
  @spec default_port() :: 443
  def default_port, do: 443
end
