defmodule EhosWeb.DeploymentGraphLoader do
  @moduledoc """
  Where `EhOsContract.GraphRenderer.Explorer` gets the documents it draws on a deployment's page
  (D-134, #890): only those that deployment carried, by `Ehos.Landscape.document/2`, and never an
  overlay, since what an application's log says stays in the application (D-123).

  Its `opts` is the deployment's id, which the page gave it once it had found the reader may see
  that deployment (`Ehos.Deployments.graph_deployment/3`).
  """

  @behaviour EhOsContract.GraphRenderer.Loader

  alias Ehos.Landscape

  @impl true
  def document(ref, deployment_id) do
    case Landscape.document(deployment_id, ref) do
      {:ok, document} -> {:ok, document}
      :error -> {:error, :not_carried}
    end
  end

  @impl true
  def overlay(_ref, _deployment_id), do: {:ok, nil}
end
