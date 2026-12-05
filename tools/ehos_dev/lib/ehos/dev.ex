defmodule Ehos.Dev do
  @moduledoc """
  Holds the developer tools behind the `mix ehos.*` tasks (D-27), which only a developer or CI
  runs, and finds eh-os's checkout for them (`root/0`, `path/1`).

  It stands apart from the application: nothing in EHOS depends on it, and it depends on nothing in
  EHOS, so tooling can change without touching the product. It is a Mix project of its own,
  `tools/ehos_dev`, which eh-os takes in `:dev` and `:test` only, so a production build contains
  none of it (D-159).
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
      McpInspector,
      Review,
      Tofu
    ]

  # D-159: the checkout these modules were compiled from, two levels above their project
  # (tools/ehos_dev), where eh-os's mix.exs is. The tools read the chart, the modules and the
  # documents from there, so they answer the same from eh-os's root and from their own project.
  @root Path.expand("../../../..", __DIR__)

  @doc """
  The root of the eh-os checkout the tools belong to: the directory of eh-os's `mix.exs`, whatever
  directory Mix runs in.
  """
  @spec root() :: Path.t()
  def root, do: @root

  @doc """
  A path of the checkout, given `relative` to its root, as relative to the current directory as it
  can be: from eh-os's root, the same path; from anywhere else, an absolute one.
  """
  @spec path(Path.t()) :: Path.t()
  def path(relative), do: @root |> Path.join(relative) |> Path.expand() |> Path.relative_to_cwd()

  @doc """
  What eh-os's tooling installs: this checkout's chart and OpenTofu modules (D-92), the source
  `EhosPlatform` is given by `mix ehos.cluster` and the local cluster's tests. `ehosctl`, which
  the server check runs, gives it a release instead.
  """
  @spec source() :: EhosPlatform.Source.t()
  def source, do: EhosPlatform.Source.checkout(@root)
end
