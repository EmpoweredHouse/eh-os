defmodule Ehos.Cluster.V1Alpha1.EhosApplication do
  @moduledoc """
  `EhosApplication` v1alpha1: a workload EHOS knows about, independent of where it runs.

      apiVersion: ehos.empowered.house/v1alpha1
      kind: EhosApplication
      metadata:
        name: payroll
        namespace: ehos-system
      spec:
        displayName: Payroll
  """

  use Bonny.API.Version, hub: true

  alias Ehos.Cluster.Schema

  @impl true
  def manifest do
    struct!(defaults(),
      schema: %{
        openAPIV3Schema:
          Schema.object(%{
            type: :object,
            required: ["displayName"],
            properties: %{
              displayName: %{
                type: :string,
                minLength: 1,
                description: "The name people see in the console and the CLI."
              }
            }
          })
      },
      subresources: %{status: %{}},
      additionalPrinterColumns: [
        %{name: "Display name", type: :string, jsonPath: ".spec.displayName"},
        Schema.ready_column(),
        Schema.age_column()
      ]
    )
  end
end
