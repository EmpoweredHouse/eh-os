defmodule Ehos.Operator.EnvironmentController do
  @moduledoc """
  Reconciles `EhosEnvironment` objects.

  In Stage 3 it only observes: it records the generation it has seen and a `Ready` condition that
  says realising an environment is not implemented yet. The watch, the status writes, the events
  and the permissions behind them are real; creating the environment's namespace, quota and network
  rules arrives in Stage 5.
  """

  use Bonny.ControllerV2

  alias Bonny.Axn
  alias Ehos.Operator.Condition

  # Skips a change it has already seen, and records the generation it saw.
  step(Bonny.Pluggable.SkipObservedGenerations)
  step(:handle_event)

  @doc false
  @spec handle_event(Axn.t(), keyword()) :: Axn.t()
  def handle_event(%Axn{action: action} = axn, _opts)
      when action in [:add, :modify, :reconcile] do
    ready = %{
      "type" => "Ready",
      "status" => "False",
      "reason" => "NotImplemented",
      "message" => "Environments are observed but not yet realised; that arrives in Stage 5.",
      "observedGeneration" => get_in(axn.resource, ["metadata", "generation"])
    }

    now = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

    axn
    |> Axn.update_status(fn status ->
      Map.update(
        status,
        "conditions",
        [Map.put(ready, "lastTransitionTime", now)],
        fn conditions ->
          Condition.put(conditions, ready, now)
        end
      )
    end)
    |> announce(action)
  end

  def handle_event(%Axn{action: :delete} = axn, _opts), do: axn

  # An event marks a change the operator has seen. Periodic reconciliation changes nothing, and an
  # event for every pass would bury the ones that matter.
  defp announce(axn, :reconcile), do: axn

  defp announce(axn, _action),
    do:
      Axn.success_event(axn,
        reason: "Observed",
        message: "The operator has seen this environment."
      )
end
