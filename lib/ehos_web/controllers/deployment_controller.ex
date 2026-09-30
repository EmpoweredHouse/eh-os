defmodule EhosWeb.DeploymentController do
  @moduledoc """
  `POST /api/deployments?environment=<name>&image=<repository>@sha256:<digest>`: deploys an image,
  by digest, with its application manifest, to an environment, as the console's deploy page does
  (D-52, D-53). The body is the manifest, an `ehos.manifest/v2`, read as it was sent, as a
  submission's is; the caller is authenticated by `EhosWeb.Plugs.APIAuth`, and
  `Ehos.Deployments.deploy/4` authorizes, decides and records.

  | Status | When |
  | --- | --- |
  | 201 | The deployment was decided, its objects are written, and it is `activating` |
  | 403 | The caller does not hold `ehos.application.deploy` there, or `ehos.application.register` as well for a manifest that puts another authority in force (D-52) |
  | 404 | No environment has that name, or it was removed while the deployment was decided |
  | 409 | The environment cannot take it: a need it cannot bind (FM-28), a database the application used there and the manifest drops, a name another application's is there, a name or a host too long, a schema another binding holds, or a binding that moved meanwhile; or a later deployment of the application there was decided first, and this one is `superseded` |
  | 413 | The body is larger than a manifest may be (`EhosWeb.Plugs.RawBody`) |
  | 422 | The environment or the image is missing, the image is not pinned by digest, or the manifest is refused, with `errors.reasons` as a submission's |
  | 503 | The deployment was decided, and the cluster did not take its objects: it is `failed`, with `failure` saying why |

  Every refusal is recorded, with why, but a 413, a missing parameter, and a name no environment has.
  A 503 is a decision recorded, and a deployment that failed.
  """

  use EhosWeb, :controller

  alias Ehos.Deployments
  alias Ehos.Environments

  @conflicts %{
    unbound: "the environment cannot bind what the manifest needs; its preview says why",
    database_kept: "the application used a database in the environment, which stays bound",
    name_taken: "an entry is named as another application's entry in the environment",
    name_too_long: "an entry's name, <application>-<entry>, would be longer than 63 characters",
    host_too_long: "a public entry's address would be longer than 253 characters",
    object_taken: "the deployment's object, <application>-<environment>, is another's",
    schema_taken: "the schema the application would get is another binding's",
    binding_moved: "the application's binding moved while the deployment was decided"
  }

  @doc false
  def create(conn, _params) do
    conn = fetch_query_params(conn)

    with {:ok, name, image} <- parameters(conn.query_params),
         {:ok, environment} <- environment(name) do
      conn.assigns.current_scope
      |> Deployments.deploy(environment, image, conn.private.ehos_raw_body)
      |> respond(conn)
    else
      {:error, status, detail} -> conn |> put_status(status) |> json(%{errors: %{detail: detail}})
    end
  end

  defp parameters(%{"environment" => name, "image" => image})
       when is_binary(name) and is_binary(image),
       do: {:ok, name, image}

  defp parameters(_params),
    do: {:error, :unprocessable_entity, "this needs the parameters environment and image"}

  defp environment(name) do
    case Environments.get_environment_by_name(name) do
      nil -> {:error, :not_found, "there is no environment of that name"}
      environment -> {:ok, environment}
    end
  end

  defp respond({:ok, deployment}, conn),
    do: conn |> put_status(:created) |> json(body(deployment))

  defp respond({:error, reasons}, conn) when is_list(reasons) do
    conn
    |> put_status(:unprocessable_entity)
    |> json(%{errors: %{detail: "the manifest is refused", reasons: reasons}})
  end

  defp respond({:error, :forbidden}, conn) do
    detail =
      "this needs ehos.application.deploy in the environment, and ehos.application.register " <>
        "there as well when the manifest puts another authority in force"

    conn |> put_status(:forbidden) |> json(%{errors: %{detail: detail}})
  end

  defp respond({:error, :not_found}, conn),
    do: conn |> put_status(:not_found) |> json(%{errors: %{detail: "the environment is removed"}})

  defp respond({:error, :invalid_image}, conn) do
    detail =
      "the image is named by digest, <registry>[:<port>]/<repository>@sha256:<64 hexadecimal " <>
        "digits>, in lowercase ASCII"

    conn |> put_status(:unprocessable_entity) |> json(%{errors: %{detail: detail}})
  end

  defp respond({:error, {:cluster_refused, deployment}}, conn) do
    detail = "the cluster did not take the deployment's objects, so it failed"

    conn
    |> put_status(:service_unavailable)
    |> json(Map.put(body(deployment), :errors, %{detail: detail}))
  end

  defp respond({:error, {:superseded, deployment}}, conn) do
    detail = "a later deployment of the application there was decided first, so this one is not"

    conn
    |> put_status(:conflict)
    |> json(Map.put(body(deployment), :errors, %{detail: detail}))
  end

  defp respond({:error, reason}, conn) when is_map_key(@conflicts, reason),
    do: conn |> put_status(:conflict) |> json(%{errors: %{detail: @conflicts[reason]}})

  defp respond({:error, %Ecto.Changeset{}}, conn) do
    conn
    |> put_status(:conflict)
    |> json(%{errors: %{detail: "the deployment could not be recorded"}})
  end

  defp body(deployment) do
    %{
      deployment: deployment.id,
      image: deployment.image,
      digest: deployment.manifest_digest,
      authority_digest: deployment.authority_digest,
      state: deployment.state,
      failure: deployment.failure
    }
  end
end
