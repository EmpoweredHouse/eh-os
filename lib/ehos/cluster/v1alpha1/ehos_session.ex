defmodule Ehos.Cluster.V1Alpha1.EhosSession do
  @moduledoc """
  `EhosSession` v1alpha1: a person's database session on one application in one environment, from
  which the operator makes the session's role on the binding's instance (D-171).

      apiVersion: ehos.empowered.house/v1alpha1
      kind: EhosSession
      metadata:
        name: ehos-s-k3v9q0w2m7d1x8c4b6na
        namespace: ehos-system
      spec:
        application: ledger
        environment: production
        level: read
        role: ehos_s_k3v9q0w2m7d1x8c4b6na
        verifier: SCRAM-SHA-256$4096:<salt>$<StoredKey>:<ServerKey>
        publicKey: <the session's public key, base64>
        end: "2026-11-13T18:00:00Z"

  The object is named after its role, `-` for `_`. `level` names the binding's group the role is
  a member of: `<schema>_read` or `<schema>_write`. `verifier` is what verifies the password the
  person's client made, never the password: a SCRAM-SHA-256 verifier, whole, as
  `Ehos.Cluster.scram_verifier/0` says. `publicKey` is the session's key (D-149), which the data
  gateway checks; the operator does not read it. `end` is when the role stops signing in.

  Nothing but `end` changes once written, and `end` only moves earlier: a session is ended early,
  never lengthened. The operator holds `end` to the installation's ceiling from the object's
  creation, and reports in `status` when the role is applied, when its end is, and when it is
  dropped.
  """

  use Bonny.API.Version, hub: true

  alias Ehos.Cluster.Schema

  # An application's name (Ehos.Cluster.application_name/0) and an environment's, as an
  # EhosDeployment holds them.
  @environment ~S"^[a-z0-9]([-a-z0-9]{0,52}[a-z0-9])?$"

  @impl true
  def manifest do
    struct!(defaults(),
      schema: %{
        openAPIV3Schema:
          %{
            type: :object,
            required: [
              "application",
              "environment",
              "level",
              "role",
              "verifier",
              "publicKey",
              "end"
            ],
            properties: %{
              application:
                unchanged(%{
                  type: :string,
                  maxLength: Ehos.Cluster.max_application_name(),
                  pattern: Ehos.Cluster.application_name(),
                  description: "The application whose data the session reaches."
                }),
              environment:
                unchanged(%{
                  type: :string,
                  maxLength: 54,
                  pattern: @environment,
                  description: "The environment of the application's deployment it reaches."
                }),
              level:
                unchanged(%{
                  type: :string,
                  enum: ["read", "write"],
                  description: "The binding's group the role is a member of: _read or _write."
                }),
              role:
                unchanged(%{
                  type: :string,
                  maxLength: 27,
                  pattern: Ehos.Cluster.session_role(),
                  description: "The role's name in PostgreSQL: ehos_s_ and 20 characters."
                }),
              verifier:
                unchanged(%{
                  type: :string,
                  maxLength: 256,
                  pattern: Ehos.Cluster.scram_verifier(),
                  description:
                    "The SCRAM-SHA-256 verifier of the password the person's client made (D-171)."
                }),
              publicKey:
                unchanged(%{
                  type: :string,
                  minLength: 1,
                  maxLength: 1024,
                  pattern: ~S"^[A-Za-z0-9+/]+={0,2}$",
                  description:
                    "The session's public key, in base64, for the data gateway (D-149)."
                }),
              end: %{
                type: :string,
                format: :"date-time",
                description: "When the role stops signing in. It only moves earlier.",
                "x-kubernetes-validations": [
                  %{
                    rule: "timestamp(self) <= timestamp(oldSelf)",
                    message: "A session's end only moves earlier."
                  }
                ]
              }
            }
          }
          |> Schema.object(%{
            secretResourceVersion: %{
              type: :string,
              description:
                "The version of the role's Secret CloudNativePG first applied; a later one ends the session."
            },
            writtenSecretResourceVersion: %{
              type: :string,
              description:
                "The version of the role's Secret the operator created, kept before it wrote the role; CloudNativePG must first apply this one."
            }
          })
          |> Map.put(:"x-kubernetes-validations", [
            %{
              rule: "self.metadata.name == self.spec.role.replace('_', '-')",
              message: "An EhosSession is named after its role, with - for _."
            }
          ])
      },
      subresources: %{status: %{}},
      additionalPrinterColumns: [
        %{name: "Application", type: :string, jsonPath: ".spec.application"},
        %{name: "Environment", type: :string, jsonPath: ".spec.environment"},
        %{name: "Level", type: :string, jsonPath: ".spec.level"},
        %{name: "End", type: :string, jsonPath: ".spec.end"},
        %{
          name: "Applied",
          type: :string,
          jsonPath: ~s|.status.conditions[?(@.type=="RoleApplied")].status|
        },
        Schema.age_column()
      ]
    )
  end

  defp unchanged(field),
    do:
      Map.put(field, :"x-kubernetes-validations", [
        %{rule: "self == oldSelf", message: "Only a session's end changes once it is written."}
      ])
end
