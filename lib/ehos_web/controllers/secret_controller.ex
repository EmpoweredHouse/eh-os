defmodule EhosWeb.SecretController do
  @moduledoc """
  An application's secrets through EHOS's API (D-99, D-103, #503), for a caller
  `EhosWeb.Plugs.APIAuth` has authenticated, by the same functions as the console's
  (`Ehos.Secrets`):

  - `GET …/secrets` lists them: each name, its current version and its versions, who set each and
    when. Never a value, to anyone (FM-24);
  - `PUT …/secrets/:secret` with `{"value": "…"}` in the body sets one: a new version, the first if
    there was none;
  - `DELETE …/secrets/:secret` deletes one with every version, refused `in_use` while a deployment
    resolves to it.

  `…` is `/api/v1/applications/:name/environments/:environment`, an environment's secrets, or
  `/api/v1/applications/:name/templates/:template`, a template's defaults for the application.

  A value is taken from the body alone: one in the query string, which a proxy or a log may keep,
  is refused `value_in_query` and nothing is set.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4, refuse: 5]

  alias Ehos.Secrets

  @doc false
  def index(conn, %{"name" => application} = params) do
    case Secrets.list(conn.assigns.current_scope, application, where(params)) do
      {:ok, secrets} ->
        conn
        |> put_resp_header("cache-control", "no-store")
        |> json(%{application: application, secrets: Enum.map(secrets, &listed/1)})

      {:error, reason} ->
        refused(conn, reason, params)
    end
  end

  @doc false
  def update(conn, %{"name" => application, "secret" => name} = params) do
    if Map.has_key?(conn.query_params, "value") do
      refuse(
        conn,
        :bad_request,
        :value_in_query,
        "A secret's value goes in the request's body, as {\"value\": \"…\"}, never in its address."
      )
    else
      value = conn.body_params["value"]

      # Guarded: a crash inside it is answered 503, and its report never carries the value (#506).
      case Secrets.set_guarded(
             conn.assigns.current_scope,
             application,
             where(params),
             name,
             value
           ) do
        {:ok, %{version: version, rotated: rotated}} ->
          json(conn, %{
            secret: %{name: name, version: version},
            rotated: Enum.map(rotated, & &1.id)
          })

        {:error, reason} ->
          refused(conn, reason, params)
      end
    end
  end

  @doc false
  def delete(conn, %{"name" => application, "secret" => name} = params) do
    case Secrets.delete(conn.assigns.current_scope, application, where(params), name) do
      {:ok, secret} ->
        json(conn, %{secret: %{name: secret.name, version: secret.current_version}})

      {:error, reason} ->
        refused(conn, reason, params)
    end
  end

  defp where(%{"environment" => environment}), do: {:environment, environment}
  defp where(%{"template" => template}), do: {:template, template}

  defp listed(secret) do
    %{
      name: secret.name,
      version: secret.version,
      updated_at: secret.updated_at,
      versions:
        Enum.map(secret.versions, fn version ->
          %{version: version.version, set_by: version.set_by, set_at: version.set_at}
        end)
    }
  end

  defp refused(conn, :forbidden, params) do
    refuse(
      conn,
      :forbidden,
      :forbidden,
      "Managing #{params["name"]}'s secrets #{place(params)} needs ehos.secret.manage there; " <>
        "seeing which it has needs that or ehos.application.deploy."
    )
  end

  defp refused(conn, :not_found, params) do
    refuse(
      conn,
      :not_found,
      :not_found,
      "No application is named #{params["name"]}, nothing is #{place(params)}, " <>
        "or no secret is named #{params["secret"]} there."
    )
  end

  defp refused(conn, {:invalid, field, rule}, _params) do
    refuse(conn, :unprocessable_entity, :invalid, "A secret's #{field} is #{rule}.", %{
      fields: %{field => [rule]}
    })
  end

  defp refused(conn, :not_its_environment, params) do
    refuse(
      conn,
      :conflict,
      :not_its_environment,
      "#{params["environment"]} is an ephemeral environment of another application: " <>
        "#{params["name"]} has no secrets there."
    )
  end

  defp refused(conn, {:in_use, deployments}, params) do
    refuse(
      conn,
      :conflict,
      :in_use,
      "#{params["secret"]} is what a deployment #{place(params)} runs with; " <>
        "it is deleted once no deployment that may be in force resolves to it.",
      %{deployments: deployments}
    )
  end

  defp refused(conn, :secrets_unavailable, _params) do
    refuse(
      conn,
      :service_unavailable,
      :secrets_unavailable,
      "The secret store did not answer, so nothing was set. Try again."
    )
  end

  # #506: a refusal no clause above names, as one `Ehos.Secrets` may add later, would otherwise
  # raise with `params`, the value among them, in Bandit's report; it is answered as the store
  # not taking the change. Dialyzer sees the clauses above cover today's type, which is the point:
  # this one is for the next reason, so its "can never match" is silenced for this function alone.
  @dialyzer {:no_match, refused: 3}
  defp refused(conn, _reason, params), do: refused(conn, :secrets_unavailable, params)

  defp place(%{"environment" => environment}), do: "in #{environment}"
  defp place(%{"template" => template}), do: "as template #{template}'s default"
end
