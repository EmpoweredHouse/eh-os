defmodule Mix.Tasks.Ehos.Cluster do
  @shortdoc "Runs EHOS on a local Kubernetes cluster"

  @moduledoc """
  Runs EHOS on a local k3d cluster, installed from its distribution chart.

      $ mix ehos.cluster up       # create the cluster, install CloudNativePG and cert-manager, then deploy
      $ mix ehos.cluster deploy   # build the image and install or upgrade EHOS with it
      $ mix ehos.cluster status   # EHOS's pods
      $ mix ehos.cluster down     # delete the cluster and its registry
      $ mix ehos.cluster ledger   # build and deploy the closing test's application beside EHOS

  When `up` or `deploy` finishes, EHOS answers on https://ehos.localhost, with a certificate
  signed by the cluster's own CA, whose certificate is in `_build/k3d/ca.crt` (D-45). The cluster
  is described by `deploy/k3d/ehos.yaml`; see `Ehos.Dev.Cluster` for what each command does, and
  `Ehos.Dev.Ledger` for `ledger`, which the closing test (`test/cluster/closing_test.exs`) also
  runs itself.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.Cluster
  alias Ehos.Dev.Ledger

  @commands %{
    "up" => {Cluster, :up},
    "deploy" => {Cluster, :deploy},
    "down" => {Cluster, :down},
    "status" => {Cluster, :status},
    "ledger" => {Ledger, :deploy}
  }

  @impl Mix.Task
  def run(args) do
    {module, command} =
      case args do
        [name] when is_map_key(@commands, name) -> Map.fetch!(@commands, name)
        _other -> Mix.raise("Usage: mix ehos.cluster up | deploy | status | down | ledger")
      end

    progress = fn line -> Mix.shell().info([:cyan, "==> ", :reset, line]) end

    case apply(module, command, [[progress: progress]]) do
      {:ok, message} -> Mix.shell().info(message)
      {:error, message} -> Mix.raise(message)
    end
  end
end
