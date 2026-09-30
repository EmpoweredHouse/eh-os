defmodule Ehos.Cluster.Schema do
  @moduledoc false
  # OpenAPI schema pieces every EHOS kind shares: an object with a required spec and a status the
  # operator writes, holding the observed generation and standard Kubernetes conditions (D-28).

  @doc """
  The schema of a whole object, given the schema of its `spec`, and the fields a kind's status
  holds beyond the observed generation and the conditions.
  """
  @spec object(map(), map()) :: map()
  def object(spec, status_fields \\ %{}) do
    %{
      type: :object,
      required: ["spec"],
      properties: %{spec: spec, status: status(status_fields)}
    }
  end

  @doc "The printer column showing an object's `Ready` condition."
  @spec ready_column() :: map()
  def ready_column do
    %{name: "Ready", type: :string, jsonPath: ~s|.status.conditions[?(@.type=="Ready")].status|}
  end

  @doc "The printer column showing an object's age."
  @spec age_column() :: map()
  def age_column, do: %{name: "Age", type: :date, jsonPath: ".metadata.creationTimestamp"}

  defp status(fields) do
    %{
      type: :object,
      description: "Written by the operator only.",
      properties:
        %{
          observedGeneration: %{type: :integer, format: :int64},
          conditions: %{
            type: :array,
            "x-kubernetes-list-type": :map,
            "x-kubernetes-list-map-keys": ["type"],
            items: condition()
          }
        }
        |> Map.merge(fields)
    }
  end

  # The shape of metav1.Condition.
  defp condition do
    %{
      type: :object,
      required: ["type", "status", "reason", "lastTransitionTime"],
      properties: %{
        type: %{type: :string},
        status: %{type: :string, enum: ["True", "False", "Unknown"]},
        reason: %{type: :string},
        message: %{type: :string},
        observedGeneration: %{type: :integer, format: :int64},
        lastTransitionTime: %{type: :string, format: :"date-time"}
      }
    }
  end
end
