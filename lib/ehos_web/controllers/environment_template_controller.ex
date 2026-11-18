defmodule EhosWeb.EnvironmentTemplateController do
  @moduledoc """
  Lists, creates and changes the templates ephemeral environments are made from (D-98), through
  EHOS's API, for a caller `EhosWeb.Plugs.APIAuth` has authenticated. Each call goes through the
  function the Templates page calls, which authorizes, decides and records, so the API is never
  wider than the console; `docs/environments-api.md` describes each one.

  A template is named by its name, and its default resource by the kind of need it is for. A
  change asks for its capability before it looks up any name the caller gave, as
  `EhosWeb.EnvironmentController` does, and a refusal answers with the page's own sentence
  (`EhosWeb.TemplatesLive.refusal/1`).
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4, refuse_changeset: 3]

  alias Ehos.Environments.{Template, TemplateBinding, Templates}
  alias Ehos.Resources
  alias Ehos.Secrets
  alias EhosWeb.TemplatesLive

  @doc "`GET /api/v1/environment-templates`: the environment templates."
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params) do
    case Templates.list(conn.assigns.current_scope) do
      {:ok, templates} ->
        kept = Secrets.on_templates(conn.assigns.current_scope, templates)
        json(conn, %{templates: Enum.map(templates, &template(&1, kept[&1.id]))})

      {:error, :forbidden} ->
        unreadable(conn)
    end
  end

  @doc "`GET /api/v1/environment-templates/:name`: one environment template."
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"name" => name}) do
    case Templates.fetch(conn.assigns.current_scope, name) do
      {:ok, found} -> json(conn, %{template: template(conn, found)})
      {:error, :forbidden} -> unreadable(conn)
      {:error, :not_found} -> no_template(conn)
    end
  end

  @doc "`POST /api/v1/environment-templates`: creates an environment template."
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    attrs = Map.take(params, ["name", "seed_profile", "default", "quota", "limits"])

    case Templates.create(conn.assigns.current_scope, attrs) do
      {:ok, created} ->
        conn |> put_status(:created) |> json(%{template: template(created, Secrets.none_kept())})

      {:error, reason} ->
        refused(conn, reason)
    end
  end

  @doc "`PATCH /api/v1/environment-templates/:name`: changes an environment template."
  @spec update(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def update(conn, %{"name" => name} = params) do
    scope = conn.assigns.current_scope
    attrs = Map.take(params, ["seed_profile", "default", "quota", "limits"])

    with :ok <- Templates.may_manage(scope, "environment_template.update", %{"name" => name}),
         {:ok, found} <- template_named(name),
         {:ok, updated} <- Templates.update(scope, found, attrs) do
      json(conn, %{template: template(conn, updated)})
    else
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc "`DELETE /api/v1/environment-templates/:name`: removes an environment template."
  @spec delete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete(conn, %{"name" => name}) do
    scope = conn.assigns.current_scope

    with :ok <- Templates.may_manage(scope, "environment_template.remove", %{"name" => name}),
         {:ok, found} <- template_named(name),
         {:ok, removed} <- Secrets.remove_template(scope, found) do
      json(conn, %{template: %{name: removed.name}})
    else
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc "Names a resource as the template's default for the resource's kind of need."
  @spec bind(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def bind(conn, %{"name" => name} = params) do
    scope = conn.assigns.current_scope
    given = Map.merge(Map.take(params, ["resource"]), %{"template" => name})

    with :ok <- Templates.may_manage(scope, "environment_template.bind", given),
         {:ok, found} <- template_named(name),
         {:ok, binding} <- bind_named(scope, found, params) do
      conn |> put_status(:created) |> json(%{binding: listed_binding(binding)})
    else
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc """
  `DELETE /api/v1/environment-templates/:name/bindings/:kind`: removes the template's default
  resource for a kind of need.
  """
  @spec unbind(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def unbind(conn, %{"name" => name, "kind" => kind}) do
    scope = conn.assigns.current_scope
    given = %{"template" => name, "kind" => kind}

    with :ok <- Templates.may_manage(scope, "environment_template.unbind", given),
         {:ok, found} <- template_named(name),
         {:ok, removed} <- Templates.unbind(scope, found, kind) do
      json(conn, %{binding: %{kind: removed.kind}})
    else
      {:error, reason} ->
        refused(conn, reason)
    end
  end

  defp template_named(name) do
    case Templates.get_template_by_name(name) do
      nil -> {:error, :not_found}
      found -> {:ok, found}
    end
  end

  # As the API has always named it: a name no resource has is `no_resource`.
  defp bind_named(scope, template, %{"resource" => name}) when is_binary(name) do
    case Resources.bind_template_named(scope, template, name) do
      {:error, :not_registered} -> {:error, :no_resource}
      result -> result
    end
  end

  defp bind_named(_scope, _template, _params), do: {:error, :resource_required}

  defp template(conn, %Template{} = found),
    do: template(found, Secrets.on_template(conn.assigns.current_scope, found))

  defp template(%Template{} = found, kept) do
    %{
      name: found.name,
      seed_profile: found.seed_profile,
      default: found.default,
      # D-98: its own, or null for the chart's.
      quota: found.quota,
      limits: found.limits,
      bindings: Enum.map(found.bindings, &listed_binding/1),
      # #988: the applications keeping secret defaults on it, named as far as the caller may list
      # their secrets (D-103), the others counted; it cannot be removed while any are.
      secret_defaults: %{
        applications: Enum.map(kept.listed, &%{name: &1.application.name, secrets: &1.secrets}),
        others: kept.others
      }
    }
  end

  defp listed_binding(%TemplateBinding{} = binding),
    do: %{
      kind: binding.kind,
      resource: binding.resource.name,
      provider: binding.resource.provider
    }

  defp unreadable(conn) do
    refuse(
      conn,
      :forbidden,
      :forbidden,
      "Reading the templates needs one of " <>
        Enum.join(Ehos.Authority.platform_capabilities(), ", ") <> "."
    )
  end

  defp no_template(conn),
    do: refuse(conn, :not_found, :not_found, TemplatesLive.refusal(:not_found))

  defp refused(conn, %Ecto.Changeset{} = changeset),
    do: refuse_changeset(conn, :unprocessable_entity, changeset)

  defp refused(conn, :resource_required),
    do: refuse(conn, :unprocessable_entity, :invalid, "resource is required.")

  defp refused(conn, :no_binding),
    do: refuse(conn, :not_found, :not_found, TemplatesLive.refusal(:no_binding))

  defp refused(conn, :no_resource),
    do: refuse(conn, :not_found, :not_found, "There is no resource of that name.")

  defp refused(conn, reason),
    do: refuse(conn, status(reason), reason, TemplatesLive.refusal(reason))

  # docs/refusals.md's kinds, as statuses.
  defp status(:forbidden), do: :forbidden
  defp status(:not_found), do: :not_found
  defp status(:across_the_line), do: :unprocessable_entity
  defp status(_reason), do: :conflict
end
