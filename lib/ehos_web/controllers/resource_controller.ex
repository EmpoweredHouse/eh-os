defmodule EhosWeb.ResourceController do
  @moduledoc """
  Lists and classifies the resources through EHOS's API, for a caller
  `EhosWeb.Plugs.APIAuth` has authenticated: listing them, as the Resources page does, and
  classifying one (D-57). Registering a resource stays a platform operation. A refusal answers
  `{"error", "message"}` with the Resources page's sentence (`EhosWeb.ResourcesLive.refusal/1`).
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Resources
  alias Ehos.Resources.Resource
  alias EhosWeb.ResourcesLive

  @doc "`GET /api/v1/resources`: the registered data resources."
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params) do
    case Resources.list(conn.assigns.current_scope) do
      {:ok, resources} ->
        json(conn, %{resources: Enum.map(resources, &resource/1)})

      {:error, :forbidden} ->
        refuse(
          conn,
          :forbidden,
          :forbidden,
          "Reading the resources needs one of " <>
            Enum.join(Ehos.Authority.platform_capabilities(), ", ") <> "."
        )
    end
  end

  @doc "Sets the class of the resource named `name`: `serves`, `production` or `non_production`."
  @spec classify(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def classify(conn, %{"name" => name} = params) do
    scope = conn.assigns.current_scope

    # The capability before the name: a caller who may not classify learns no name (#337).
    with :ok <-
           Resources.may_manage(
             scope,
             "resource.classify",
             Map.put(Map.take(params, ["serves"]), "resource", name)
           ),
         %Resource{} = resource <- Resources.get_resource_by_name(name),
         {:ok, classified} <- Resources.classify(scope, resource, serves(params)) do
      json(conn, %{resource: resource(classified)})
    else
      nil -> refuse(conn, :not_found, :not_found, "There is no resource of that name.")
      {:error, reason} -> refuse(conn, status(reason), reason, ResourcesLive.refusal(reason))
    end
  end

  # Only text reaches the decision, which refuses anything but the two classes (D-39).
  defp serves(%{"serves" => serves}) when is_binary(serves), do: serves
  defp serves(_params), do: ""

  defp resource(%Resource{} = resource) do
    %{
      name: resource.name,
      kind: resource.kind,
      provider: resource.provider,
      version: resource.version,
      serves: resource.serves
    }
  end

  defp status(:forbidden), do: :forbidden
  defp status(:invalid), do: :unprocessable_entity
  defp status(_reason), do: :conflict
end
