defmodule Ehos.Cluster.V1Alpha1.EhosResource do
  @moduledoc """
  `EhosResource` v1alpha1: a PostgreSQL database outside the installation, as the chart lists it
  under `dataResources.external`, which the operator checks and reports on (D-170).

      apiVersion: ehos.empowered.house/v1alpha1
      kind: EhosResource
      metadata:
        name: billing-db
        namespace: ehos-system
      spec:
        provider: external
        version: 17
        host: billing-db.example.com
        port: 5432
        database: ehos
        ca: |
          -----BEGIN CERTIFICATE-----
          ...
        addressRanges: [10.20.0.0/24]
        managingRoleSecret: billing-db-managing-role
        administratorRole: dba

  Only the chart writes the object, from the same values it renders into the operator's settings
  and the admission policies; the governance plane reads it and writes nothing. The operator
  checks the database the chart's settings list under the object's name, never one the spec
  alone names, and only while the two agree.

  The operator writes the check's result to `status`: the `Fit` condition, when the check ran
  (`checkedAt`), each line it checked (`checks`), the server's version, and the schemas' groups,
  each with how many direct members it has and up to twenty of them, with what each may do with
  the group. Only a person who may manage resources is to be shown the members (D-170).
  """

  use Bonny.API.Version, hub: true

  alias Ehos.Cluster.Schema

  # A resource's name, as the chart and the register hold it (D-54).
  @name ~S"^[a-z]([-a-z0-9]{0,48}[a-z0-9])?$"
  # D-170: the most members of one group the status names.
  @listed_members 20

  @doc "The most members of one group the status names (D-170)."
  @spec listed_members() :: pos_integer()
  def listed_members, do: @listed_members

  @impl true
  def manifest do
    struct!(defaults(),
      schema: %{
        openAPIV3Schema:
          %{
            type: :object,
            required: [
              "provider",
              "version",
              "host",
              "port",
              "database",
              "ca",
              "addressRanges",
              "managingRoleSecret"
            ],
            properties: %{
              provider: %{
                type: :string,
                enum: ["external"],
                description: "How the database is provided: outside the installation."
              },
              version: %{
                type: :integer,
                minimum: 16,
                maximum: 999,
                description: "The major version of PostgreSQL the chart lists."
              },
              host: %{
                type: :string,
                maxLength: 253,
                description: "The DNS name of the server, which its certificate carries."
              },
              port: %{type: :integer, minimum: 1, maximum: 65_535},
              database: %{
                type: :string,
                maxLength: 63,
                pattern: ~S"^[a-z_][a-z0-9_]{0,62}$",
                description: "The database EHOS is given on the server."
              },
              ca: %{
                type: :string,
                maxLength: 65_536,
                description: "The certificates that signed the server's, in PEM."
              },
              addressRanges: %{
                type: :array,
                minItems: 1,
                maxItems: 32,
                items: %{type: :string, maxLength: 18},
                description: "The IPv4 ranges the database answers from."
              },
              managingRoleSecret: %{
                type: :string,
                maxLength: 253,
                description: "The Secret in ehos-data that holds the managing role (D-170)."
              },
              administratorRole: %{
                type: :string,
                maxLength: 63,
                description: "The administrator's own role, given the right to grant each group."
              }
            }
          }
          |> Schema.object(status())
          |> Map.put(:"x-kubernetes-validations", [
            %{
              rule: "self.metadata.name.matches('#{@name}')",
              message:
                "An EhosResource is named as its resource: a DNS label of at most 50 characters."
            }
          ])
      },
      subresources: %{status: %{}},
      additionalPrinterColumns: [
        %{name: "Host", type: :string, jsonPath: ".spec.host"},
        %{name: "Database", type: :string, jsonPath: ".spec.database"},
        %{name: "Fit", type: :string, jsonPath: ~s|.status.conditions[?(@.type=="Fit")].status|},
        %{name: "Checked", type: :date, jsonPath: ".status.checkedAt"},
        Schema.age_column()
      ]
    )
  end

  defp status do
    %{
      checkedAt: %{
        type: :string,
        format: :"date-time",
        description: "When the check that the status reports ran."
      },
      notListedSince: %{
        type: :string,
        format: :"date-time",
        description:
          "Since when the operator's settings have not listed the resource. An hour after, the " <>
            "operator deletes the object (D-187)."
      },
      notReadAt: %{
        type: :string,
        format: :"date-time",
        description:
          "When the operator last could not read a finished check's result or the cluster's " <>
            "own ranges. Once it has not read them for 5 minutes, it reads them again 5 " <>
            "minutes after this."
      },
      notReadSince: %{
        type: :string,
        format: :"date-time",
        description:
          "Since when the operator has not read a finished check's result or the cluster's own " <>
            "ranges."
      },
      serverVersion: %{type: :string, description: "The version the server reported."},
      checkedWith: %{
        type: :object,
        description:
          "What the check signed in with: the SHA-256 of the CA it verified the server " <>
            "against, and the managing role. A provisioning Job refuses another (#1720).",
        required: ["caDigest", "role"],
        properties: %{
          caDigest: %{type: :string, pattern: "^[0-9a-f]{64}$"},
          # PGUSER as the administrator's Secret holds it: PostgreSQL cuts a longer name to 63
          # bytes and still signs it in, so the status takes what admission takes.
          role: %{type: :string, minLength: 1, maxLength: 256}
        }
      },
      checks: %{
        type: :array,
        description: "Each line the check ran, in order, and what it found.",
        items: %{
          type: :object,
          required: ["name", "passed"],
          properties: %{
            name: %{type: :string},
            passed: %{type: :boolean},
            message: %{type: :string}
          }
        }
      },
      groups: %{
        type: :array,
        description:
          "Each schema's group roles, with how many direct members each has and up to " <>
            "#{@listed_members} of them.",
        items: %{
          type: :object,
          required: ["name", "members"],
          properties: %{
            name: %{type: :string},
            members: %{type: :integer, minimum: 0},
            listed: %{
              type: :array,
              maxItems: @listed_members,
              items: %{
                type: :object,
                required: ["role", "admin", "inherit", "set"],
                properties: %{
                  role: %{type: :string},
                  admin: %{type: :boolean, description: "It may grant the group."},
                  inherit: %{type: :boolean, description: "It holds the group's rights."},
                  set: %{type: :boolean, description: "It may take the group on."}
                }
              }
            }
          }
        }
      },
      groupsOmitted: %{
        type: :integer,
        minimum: 0,
        description: "How many groups the status leaves out, past the most it lists."
      }
    }
  end
end
