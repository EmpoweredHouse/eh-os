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
  the chart's (D-98), and one that is not ephemeral those an administrator gave it, over the chart's
  (D-143). The operator applies them, holding them to the chart's ceiling again; one without them
  gets the chart's.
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
          Schema.object(
            %{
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
                  description:
                    "The environment's own ResourceQuota hard limits: an ephemeral one's from its template (D-98), any other's set through EHOS (D-143)."
                },
                limits: %{
                  type: :array,
                  maxItems: 16,
                  description:
                    "The environment's own LimitRange limits, as its quota is given (D-98, D-143).",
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
                # D-98: the operator seeds and drops data only where an environment says it is
                # ephemeral, so the type an environment was made with is the one it keeps.
                %{
                  rule: "self.type == oldSelf.type",
                  message: "An environment's type does not change."
                }
              ]
            },
            %{
              eventsAccountBytes: %{
                type: :integer,
                format: :int64,
                minimum: 1,
                description:
                  "The storage of the environment's account on the server for events, which every account's together must fit (D-206)."
              }
            }
          )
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
