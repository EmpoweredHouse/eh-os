defmodule Ehos.Operator.Condition do
  @moduledoc """
  Sets a standard Kubernetes condition in a status' list of conditions.

  It follows `meta.SetStatusCondition` from Kubernetes' Go libraries, which bonny has no equivalent
  of: a condition is identified by its `type`, and its `lastTransitionTime` changes only when its
  `status` does, so the time records when the state changed rather than when it was last seen.
  """

  @typedoc "A condition as stored in `status.conditions`, with string keys."
  @type t :: %{required(String.t()) => String.t() | integer()}

  @doc """
  Puts `condition` into `conditions`, replacing the condition of the same `type`.

  `now` is the ISO 8601 time used as `lastTransitionTime` when the status changes or the condition
  is new.

      iex> ready = %{"type" => "Ready", "status" => "False", "reason" => "Waiting"}
      iex> [condition] = Ehos.Operator.Condition.put([], ready, "2026-09-23T10:00:00Z")
      iex> condition["lastTransitionTime"]
      "2026-09-23T10:00:00Z"
  """
  @spec put([t()], t(), String.t()) :: [t()]
  def put(conditions, %{"type" => type, "status" => status} = condition, now) do
    case Enum.split_with(conditions, &(&1["type"] == type)) do
      {[%{"status" => ^status, "lastTransitionTime" => since}], others} ->
        others ++ [Map.put(condition, "lastTransitionTime", since)]

      {_previous, others} ->
        others ++ [Map.put(condition, "lastTransitionTime", now)]
    end
  end
end
