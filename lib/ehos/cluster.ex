defmodule Ehos.Cluster do
  @moduledoc """
  EHOS's objects in the Kubernetes API: the contract between the governance plane, which writes
  them, and the operator, which realises them (D-23, D-28).

  Three kinds, all namespaced in `ehos-system`, in the group `ehos.empowered.house`:

    * `EhosEnvironment` — a separate instance of the platform (`Ehos.Cluster.V1Alpha1.EhosEnvironment`)
    * `EhosApplication` — a workload EHOS knows about (`Ehos.Cluster.V1Alpha1.EhosApplication`)
    * `EhosDeployment` — one application's image, by digest, in one environment
      (`Ehos.Cluster.V1Alpha1.EhosDeployment`)

  The governance plane writes `spec`; the operator writes `status`. The YAML the distribution
  installs is generated from these definitions by `mix ehos.gen.crds`.
  """

  use Boundary,
    top_level?: true,
    deps: [],
    exports: [V1Alpha1.EhosApplication, V1Alpha1.EhosDeployment, V1Alpha1.EhosEnvironment]

  alias Bonny.API.CRD
  alias Ehos.Cluster.V1Alpha1

  @group "ehos.empowered.house"

  @doc "The API group of every EHOS object."
  @spec group() :: String.t()
  def group, do: @group

  @doc "The namespace every EHOS object lives in (D-28)."
  @spec namespace() :: String.t()
  def namespace, do: "ehos-system"

  @doc "The custom resource definitions for every EHOS kind, in a stable order."
  @spec crds() :: [CRD.t()]
  def crds do
    [
      crd("EhosEnvironment", ["ehosenv"], V1Alpha1.EhosEnvironment),
      crd("EhosApplication", ["ehosapp"], V1Alpha1.EhosApplication),
      crd("EhosDeployment", ["ehosdeploy"], V1Alpha1.EhosDeployment)
    ]
  end

  @doc """
  The manifest of each custom resource definition, as the distribution installs it.

  Every definition is labelled as part of EHOS and kept by Helm when the chart is uninstalled:
  deleting a definition deletes every object of its kind (D-30).
  """
  @spec manifests() :: [map()]
  def manifests do
    for crd <- crds() do
      crd
      |> CRD.to_manifest()
      # `kubectl get ehos` lists every kind. Set here because bonny's CRD type has no categories.
      |> put_in([:spec, :names, :categories], ["ehos"])
      |> put_in([:metadata, :labels], %{"app.kubernetes.io/part-of" => "ehos"})
      |> put_in([:metadata, :annotations], %{"helm.sh/resource-policy" => "keep"})
    end
  end

  defp crd(kind, short_names, version) do
    %CRD{
      group: @group,
      scope: :Namespaced,
      names: CRD.kind_to_names(kind, short_names),
      versions: [version]
    }
  end
end
