defmodule Ehos.Cluster.V1Alpha1.EhosEnvironment do
  @moduledoc """
  `EhosEnvironment` v1alpha1: a separate instance of the platform, with its own data, credentials
  and policies (ARCHITECTURE.md §5.2).

      apiVersion: ehos.empowered.house/v1alpha1
      kind: EhosEnvironment
      metadata:
        name: production
        namespace: ehos-system
      spec:
        type: production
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
            required: ["type"],
            properties: %{
              type: %{
                type: :string,
                enum: ["production", "ephemeral"],
                description: "Production never expires; an ephemeral environment does."
              }
            }
          })
      },
      subresources: %{status: %{}},
      additionalPrinterColumns: [
        %{name: "Type", type: :string, jsonPath: ".spec.type"},
        Schema.ready_column(),
        Schema.age_column()
      ]
    )
  end
end
