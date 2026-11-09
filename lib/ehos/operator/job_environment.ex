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

  @doc """
  The variable `name` of `variables`, as `c:variables/0` returns them. Raises `ArgumentError`
  naming only `name` when it is not set: the other variables, a password among them, stay out of
  the error and the Job's log (#1400).

      iex> Ehos.Operator.JobEnvironment.fetch!(%{"PGUSER" => "ehos_ledger_production_owner"}, "PGUSER")
      "ehos_ledger_production_owner"
  """
  @spec fetch!(%{optional(String.t()) => String.t()}, String.t()) :: String.t()
  def fetch!(variables, name) when is_map_key(variables, name), do: Map.fetch!(variables, name)
  def fetch!(_variables, name), do: raise(ArgumentError, "the job's environment lacks #{name}")
end

defmodule Ehos.Operator.JobEnvironmentImpl do
  @moduledoc "The job's process environment."

  @behaviour Ehos.Operator.JobEnvironment

  @impl true
  def variables, do: System.get_env()
end
