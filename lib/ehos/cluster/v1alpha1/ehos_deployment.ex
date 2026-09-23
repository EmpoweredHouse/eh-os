defmodule Ehos.Cluster.V1Alpha1.EhosDeployment do
  @moduledoc """
  `EhosDeployment` v1alpha1: one application's image, identified by its digest, in one
  environment (ARCHITECTURE.md §5.5).

      apiVersion: ehos.empowered.house/v1alpha1
      kind: EhosDeployment
      metadata:
        name: payroll-production
        namespace: ehos-system
      spec:
        application: payroll
        environment: production
        image: registry.example.com/payroll@sha256:<64 hex characters>

  The API server rejects an image referenced by tag: what runs must be byte for byte what was
  verified.
  """

  use Bonny.API.Version, hub: true

  alias Ehos.Cluster.Schema

  @image_by_digest ~S"^[^@\s]+@sha256:[a-f0-9]{64}$"

  @impl true
  def manifest do
    struct!(defaults(),
      schema: %{
        openAPIV3Schema:
          Schema.object(%{
            type: :object,
            required: ["application", "environment", "image"],
            properties: %{
              application: %{
                type: :string,
                minLength: 1,
                description: "The name of the EhosApplication."
              },
              environment: %{
                type: :string,
                minLength: 1,
                description: "The name of the EhosEnvironment."
              },
              image: %{
                type: :string,
                pattern: @image_by_digest,
                description: "The image, pinned by digest: <repository>@sha256:<digest>."
              }
            }
          })
      },
      subresources: %{status: %{}},
      additionalPrinterColumns: [
        %{name: "Application", type: :string, jsonPath: ".spec.application"},
        %{name: "Environment", type: :string, jsonPath: ".spec.environment"},
        Schema.ready_column(),
        Schema.age_column()
      ]
    )
  end
end
