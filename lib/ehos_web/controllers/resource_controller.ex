defmodule EhosWeb.ResourceController do
  @moduledoc """
  Lists, shows and classifies the resources through EHOS's API, for a caller
  `EhosWeb.Plugs.APIAuth` has authenticated: listing them and showing one, as the Resources pages
  do, with what the last check of a database outside the installation found (D-170), and
  classifying one (D-57). The members of each schema's groups go only to a caller who may manage
  resources. Registering a resource stays a platform operation. A refusal answers
  `{"error", "message"}` with the Resources page's sentence (`EhosWeb.ResourcesLive.refusal/1`).
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Resources
  alias Ehos.Resources.{Check, Resource}
  alias EhosWeb.ResourcesLive

  @doc "`GET /api/v1/resources`: the registered data resources."
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params) do
    case Resources.list(conn.assigns.current_scope) do
      {:ok, resources} ->
        checks = Resources.checks(resources)

        json(conn, %{
          resources: Enum.map(resources, &(&1 |> resource() |> with_state(checks[&1.name])))
        })

      {:error, :forbidden} ->
        refuse_reading(conn)
    end
  end

  @doc """
  `GET /api/v1/resources/:name`: the resource, the bindings that name it, and for a database
  outside the installation what its last check found and when (D-170).
  """
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"name" => name}) do
    case Resources.show(conn.assigns.current_scope, name) do
      {:ok, %{resource: resource, check: check, bindings: bindings}} ->
        json(conn, %{
          resource:
            resource
            |> resource()
            |> with_state(check)
            |> Map.put(:check, check(check))
            |> Map.put(:bindings, Enum.map(bindings, &bound/1))
        })

      {:error, :forbidden} ->
        refuse_reading(conn)

      {:error, :not_found} ->
        refuse(conn, :not_found, :not_found, "There is no resource of that name.")
    end
  end

  defp refuse_reading(conn) do
    refuse(
      conn,
      :forbidden,
      :forbidden,
      "Reading the resources needs one of " <>
        Enum.join(Ehos.Authority.platform_capabilities(), ", ") <> "."
    )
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
      host: resource.host,
      port: resource.port,
      database: resource.database,
      listed: resource.listed,
      serves: resource.serves
    }
  end

  # An instance in ehos-data has no check of this kind: its state is null.
  defp with_state(fields, nil), do: Map.merge(fields, %{state: nil, checked_at: nil})

  defp with_state(fields, %Check{} = check),
    do: Map.merge(fields, %{state: check.state, checked_at: check.checked_at})

  defp check(nil), do: nil

  # D-170: `listed` is nil where the reader may not manage resources: the members are left out.
  defp check(%Check{} = check) do
    %{
      message: check.message,
      server_version: check.server_version,
      lines: check.lines,
      groups: check.groups,
      groups_omitted: check.groups_omitted
    }
  end

  defp bound(binding) do
    %{
      environment: binding.environment.name,
      application: binding.application && binding.application.name,
      schema: binding.schema,
      used: not is_nil(binding.used_at),
      data_ready_at: binding.data_ready_at
    }
  end

  defp status(:forbidden), do: :forbidden
  defp status(:invalid), do: :unprocessable_entity
  defp status(_reason), do: :conflict
end
