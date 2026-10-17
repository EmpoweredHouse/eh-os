defmodule Ehos.Cluster.V1Alpha1.EhosEnvironment do
  @moduledoc """
  `EhosEnvironment` v1alpha1: a separate instance of the platform, with its own data, credentials
  and policies (docs/architecture/operation/environments.md).

      apiVersion: ehos.empowered.house/v1alpha1
      kind: EhosEnvironment
      metadata:
        name: production
        namespace: ehos-system
      spec:
        type: production

  An ephemeral environment's spec also carries the quota and limits it got from its template over
  the chart's (D-98), which the operator applies, holding them to the chart's ceiling again; one
  without them gets the chart's ephemeral ones, and production never names any.
  """

  use Bonny.API.Version, hub: true

  alias Ehos.Cluster.Schema

  # D-98: as `Ehos.Cluster.Quota` holds them; the bounds keep what the API server stores small.
  @quantity %{type: :string, maxLength: 64}
  @resources %{
    type: :object,
    properties: %{cpu: @quantity, memory: @quantity, "ephemeral-storage": @quantity}
  }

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
              },
              quota: %{
                type: :object,
                maxProperties: 16,
                additionalProperties: @quantity,
                description: "An ephemeral environment's ResourceQuota hard limits (D-98)."
              },
              limits: %{
                type: :array,
                maxItems: 16,
                description: "An ephemeral environment's LimitRange limits (D-98).",
                items: %{
                  type: :object,
                  required: ["type"],
                  properties: %{
                    type: %{type: :string, enum: ["Container"]},
                    defaultRequest: @resources,
                    default: @resources,
                    max: @resources,
                    min: @resources
                  }
                }
              }
            },
            "x-kubernetes-validations": [
              %{
                rule: "self.type == 'ephemeral' || (!has(self.quota) && !has(self.limits))",
                message: "A production environment names no quota or limits of its own."
              },
              # D-98: the operator seeds and drops data only where an environment says it is
              # ephemeral, so the type an environment was made with is the one it keeps.
              %{
                rule: "self.type == oldSelf.type",
                message: "An environment's type does not change."
              }
            ]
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
