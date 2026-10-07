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
      CommandRunner,
      CommandRunner.System,
      Doctor,
      EhosYamlDoc,
      Install,
      Ledger,
      Review,
      Server,
      Tofu
    ]
end
