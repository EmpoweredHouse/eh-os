defmodule Ehos.PassingOperator do
  @moduledoc """
  An operator pipeline for tests of where a pass runs (`Ehos.Operator.Detached`): it tells the
  test in the pass's `:test` assign which process ran it, waits for the test's `:release` when its
  `:hold` assign is set, raises when its `:crash` assign is set, and registers a callback after the
  pass that tells the test too.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  alias Bonny.Axn

  @doc false
  @spec call(Axn.t(), keyword()) :: Axn.t()
  def call(%Axn{assigns: assigns} = axn, _opts) do
    send(assigns.test, {:passed, self()})
    if assigns[:hold], do: released()
    if assigns[:crash], do: raise("the pass crashed")
    Axn.register_after_processed(axn, &after_pass/1)
  end

  defp released do
    receive do
      :release -> :ok
    end
  end

  defp after_pass(%Axn{assigns: assigns} = axn) do
    send(assigns.test, {:after, self()})
    axn
  end
end
