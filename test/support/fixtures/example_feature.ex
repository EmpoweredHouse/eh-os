defmodule Ehos.ExampleFeature do
  @moduledoc """
  An Enterprise feature that no release carries (D-247), so a test builds and checks every part of
  the license check before the first real feature exists. A test stubs
  `Ehos.Licensing.ReleaseMock`'s `features/0` with it, or passes it to its own
  `Ehos.Licensing.Node`.

  It builds an `Ehos.Licensing.Feature`, which `Ehos.Licensing` does not export, so Boundary does
  not check what it calls.
  """

  use Boundary, top_level?: true, check: [out: false]

  alias Ehos.Licensing.Feature

  @doc "The example feature `name`, with a label and the record that draws it."
  @spec feature(String.t()) :: Feature.t()
  def feature(name \\ "example_feature"),
    do: Feature.new(%{name: name, label: "The example feature #{name}", record: "D-247"})
end
