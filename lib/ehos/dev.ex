defmodule Ehos.Dev do
  @moduledoc """
  Developer tooling behind the `mix ehos.*` tasks (D-27).

  It stands apart from the application: nothing in EHOS depends on it, and it depends on nothing in
  EHOS, so tooling can change without touching the product.
  """

  use Boundary,
    top_level?: true,
    deps: [],
    exports: [
      Chart,
      Cluster,
      Diagrams,
      Doctor,
      EhosYamlDoc,
      Ledger,
      Maturity,
      Review,
      Tofu
    ]

  @doc """
  What eh-os's tooling installs: this checkout's chart and OpenTofu modules (D-92), the source
  `EhosPlatform` is given by `mix ehos.cluster` and the local cluster's tests. `ehosctl`, which
  the server check runs, gives it a release instead.
  """
  @spec source() :: EhosPlatform.Source.t()
  def source, do: EhosPlatform.Source.checkout(File.cwd!())
end
