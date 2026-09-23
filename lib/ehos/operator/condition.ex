defmodule Ehos.Operator.Condition do
  @moduledoc """
  Sets a standard Kubernetes condition in a status' list of conditions.

  It follows `meta.SetStatusCondition` from Kubernetes' Go libraries, which bonny has no equivalent
  of: a condition is identified by its `type` and keeps its place in the list, and its
  `lastTransitionTime` changes only when its `status` does, so the time records when the state
  changed rather than when it was last seen.
  """

  @typedoc "A condition as stored in `status.conditions`, with string keys."
  @type t :: %{required(String.t()) => String.t() | integer()}

  @doc """
  Puts `condition` into `conditions`, replacing the condition of the same `type` where it stands, or
  appending it when there is none.

  `now` is the ISO 8601 time used as `lastTransitionTime` when the status changes or the condition
  is new.

      iex> ready = %{"type" => "Ready", "status" => "False", "reason" => "Waiting"}
      iex> [condition] = Ehos.Operator.Condition.put([], ready, "2026-09-23T10:00:00Z")
      iex> condition["lastTransitionTime"]
      "2026-09-23T10:00:00Z"
  """
  @spec put([t()], t(), String.t()) :: [t()]
  def put(conditions, %{"type" => type} = condition, now) do
    case Enum.find_index(conditions, &(&1["type"] == type)) do
      nil -> conditions ++ [transition(condition, nil, now)]
      index -> List.update_at(conditions, index, &transition(condition, &1, now))
    end
  end

  defp transition(%{"status" => status} = condition, previous, now) do
    since =
      case previous do
        %{"status" => ^status, "lastTransitionTime" => since} -> since
        _new_or_changed -> now
      end

    Map.put(condition, "lastTransitionTime", since)
  end
end
