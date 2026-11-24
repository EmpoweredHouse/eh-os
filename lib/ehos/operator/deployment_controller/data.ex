defmodule Ehos.Operator.DeploymentController.Data do
  @moduledoc """
  Applies a deployment's data binding (D-54), which `Ehos.Operator.DeploymentController` reports
  as `DataReady`, through the provider of its resource: `Data.CloudNativePG` for an instance in
  `ehos-data`, `Data.External` for a database outside the installation the chart lists (D-170).
  The chart's settings say which, never the deployment's spec, which the governance plane writes;
  the spec's `location` only holds the operator to the place the register resolved
  (`Ehos.Operator.Place`).

  Either answers the grants Job that succeeded, and, once the grants for this binding and image
  have succeeded, checks what the operator made, writes nothing it wrote before and runs no Job
  again.
  """

  alias Ehos.Operator.{Binding, Environment, Place}
  alias Ehos.Operator.DeploymentController.Data.{CloudNativePG, External}
  alias Ehos.Operator.DeploymentController.Objects

  @doc """
  Provisions `binding`'s data, and answers the grants Job that succeeded. `granted` is the one the
  deployment's status keeps.
  """
  @callback provision(K8s.Conn.t(), Binding.t(), Environment.t(), String.t() | nil) ::
              {:ok, String.t()} | Objects.error()

  @doc """
  Provisions `binding`'s data through its resource's provider (`c:provision/4`), only where the
  governance plane resolved it (D-196, `Ehos.Operator.Place`): a binding whose place the settings
  no longer give waits with `ResourceMoved`, and nothing is written for it.
  """
  @spec provision(K8s.Conn.t(), Binding.t(), Environment.t(), String.t() | nil) ::
          {:ok, String.t()} | Objects.error()
  def provision(conn, binding, settings, granted) do
    with :ok <- Place.agrees(binding, settings),
         do: provider(binding, settings).provision(conn, binding, settings, granted)
  end

  @doc "The provider of `binding`'s resource, as the chart's settings say."
  @spec provider(Binding.t(), Environment.t()) :: module()
  def provider(%Binding{resource: resource}, settings),
    do: if(Environment.outside?(settings, resource), do: External, else: CloudNativePG)
end
