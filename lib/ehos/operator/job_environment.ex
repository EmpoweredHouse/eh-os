defmodule Ehos.Operator.JobEnvironment do
  @moduledoc """
  The variables a database job reads, the grants (`Ehos.Operator.Grants`) and the reclaim
  (`Ehos.Operator.Reclaim`), which `bin/ehos eval` runs in an environment's namespace with the
  variables `Ehos.Operator.Binding` sets (D-160).

  A test expects `Ehos.Operator.JobEnvironmentMock` with the variables it means. The
  implementation is `Ehos.Operator.JobEnvironmentImpl`, chosen at compile time with
  `config :ehos, Ehos.Operator.JobEnvironment, impl: …`.
  """

  @doc "Every variable of the job's process environment, by name."
  @callback variables() :: %{optional(String.t()) => String.t()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Operator.JobEnvironmentImpl do
  @moduledoc "The job's process environment."

  @behaviour Ehos.Operator.JobEnvironment

  @impl true
  def variables, do: System.get_env()
end
