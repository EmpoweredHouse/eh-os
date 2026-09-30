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
        data:
          resource: shared
          schema: payroll_production

  The API server rejects an image referenced by tag: what runs must be byte for byte what was
  verified.

  `data` is the binding the governance plane resolved for the manifest's database (D-54): the data
  resource, a CloudNativePG `Cluster` in `ehos-data`, and the schema, `<application>_<environment>`,
  which also names its two roles, `<schema>_owner` and `<schema>_app`. The operator provisions it
  (D-55). Without it the deployment needs no database.
  """

  use Bonny.API.Version, hub: true

  alias Ehos.Cluster.Schema

  @image_by_digest ~S"^[^@\s]+@sha256:[a-f0-9]{64}$"

  # An application's name (Ehos.Applications.Manifest.Strict) and an environment's
  # (Ehos.Environments.Environment), which reach object names and API paths.
  @application ~S"^[a-z]([-a-z0-9]{0,61}[a-z0-9])?$"
  @environment ~S"^[a-z0-9]([-a-z0-9]{0,52}[a-z0-9])?$"

  # A CloudNativePG Cluster's name, and a schema's (Ehos.Resources): 57 leaves room for `_owner`.
  @resource ~S"^[a-z]([-a-z0-9]{0,48}[a-z0-9])?$"
  @schema ~S"^[a-z][a-z0-9_]{0,56}$"

  @impl true
  def manifest do
    struct!(defaults(),
      schema: %{
        openAPIV3Schema:
          %{
            type: :object,
            required: ["application", "environment", "image"],
            # D-54: the schema is the application's in the environment, and a binding a deployment
            # was given does not move; the operator provisions nothing else (D-55).
            "x-kubernetes-validations": [
              %{
                rule:
                  "!has(self.data) || self.data.schema == " <>
                    "(self.application + '_' + self.environment).replace('-', '_')",
                message: "spec.data.schema must be <application>_<environment>, with - as _."
              },
              %{
                rule: "!has(oldSelf.data) || (has(self.data) && self.data == oldSelf.data)",
                message: "spec.data does not move once given."
              },
              %{
                rule:
                  "self.application == oldSelf.application && " <>
                    "self.environment == oldSelf.environment",
                message: "A deployment's application and environment do not change."
              }
            ],
            properties: %{
              application: %{
                type: :string,
                pattern: @application,
                description: "The name of the EhosApplication."
              },
              environment: %{
                type: :string,
                pattern: @environment,
                description: "The name of the EhosEnvironment."
              },
              image: %{
                type: :string,
                pattern: @image_by_digest,
                description: "The image, pinned by digest: <repository>@sha256:<digest>."
              },
              data: %{
                type: :object,
                required: ["resource", "schema"],
                description: "The data binding the governance plane resolved (D-54).",
                properties: %{
                  resource: %{
                    type: :string,
                    pattern: @resource,
                    description: "The data resource: a CloudNativePG Cluster in ehos-data."
                  },
                  schema: %{
                    type: :string,
                    pattern: @schema,
                    description: "The schema, <application>_<environment>, and its roles' prefix."
                  }
                }
              }
            }
          }
          |> Schema.object(%{
            grantsJob: %{
              type: :string,
              description: "The grants Job that last succeeded for this binding (D-54)."
            }
          })
          # One deployment per application and environment, which the operator's objects there
          # are named after.
          |> Map.put(:"x-kubernetes-validations", [
            %{
              rule: "self.metadata.name == self.spec.application + '-' + self.spec.environment",
              message: "An EhosDeployment is named <application>-<environment>."
            }
          ])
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
