defmodule Ehos.RecordingOperator do
  @moduledoc """
  An operator pipeline that runs nothing and tells the process that ran it which object it was
  given, for tests of what runs a pass (`Ehos.Operator.OneAtATime`).
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  @doc false
  @spec call(Bonny.Axn.t(), keyword()) :: Bonny.Axn.t()
  def call(axn, _opts) do
    send(self(), {:passed, axn.action, axn.resource["metadata"]["name"]})
    axn
  end
end
