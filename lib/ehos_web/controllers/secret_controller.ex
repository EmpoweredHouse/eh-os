defmodule EhosWeb.SecretController do
  @moduledoc """
  Lists, sets and deletes an application's secrets through EHOS's API (D-99, D-103), for a caller
  `EhosWeb.Plugs.APIAuth` has authenticated, by the same functions as the console's
  (`Ehos.Secrets`):

  - `GET …/secrets` lists them: each name, its current version and its versions, who set each and
    when. Never a value, to anyone;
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

  alias Ehos.Deployments
  alias Ehos.Secrets
  alias EhosWeb.ApplicationLive

  @doc "`GET …/secrets`: an environment's or a template's secrets, never a value."
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, %{"name" => application} = params) do
    case Secrets.list(conn.assigns.current_scope, application, where(params)) do
      {:ok, secrets} ->
        conn
        |> put_resp_header("cache-control", "no-store")
        |> json(%{application: application, secrets: Enum.map(secrets, &listed/1)})

      # The page lists secrets to whoever may deploy there too, and refuses no listing.
      {:error, :forbidden} ->
        refuse(
          conn,
          :forbidden,
          :forbidden,
          "You cannot see the secrets of #{application} #{seen(params, application)}. Ask a " <>
            "person who manages role bindings for a role that grants ehos.secret.manage or " <>
            "ehos.application.deploy #{held(params, application)}."
        )

      {:error, :not_found} ->
        refuse(
          conn,
          :not_found,
          :not_found,
          "EHOS has no application #{application}, or no #{place(params)}. Check the names."
        )
    end
  end

  @doc "`PUT …/secrets/:secret`: sets a secret's new version from the body."
  @spec update(Plug.Conn.t(), map()) :: Plug.Conn.t()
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
      case Deployments.set_secret_guarded(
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

  @doc "`DELETE …/secrets/:secret`: deletes a secret with every version."
  @spec delete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete(conn, %{"name" => application, "secret" => name} = params) do
    case Deployments.delete_secret(conn.assigns.current_scope, application, where(params), name) do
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

  # The application page's sentences (EhosWeb.ApplicationLive.Secrets), but for a name that names
  # nothing, where the page asks for a reload.
  defp refused(conn, :forbidden, params),
    do: refuse(conn, :forbidden, :forbidden, said(:forbidden, params))

  defp refused(conn, :not_found, params) do
    refuse(
      conn,
      :not_found,
      :not_found,
      "EHOS has no application #{params["name"]}, no #{place(params)}, " <>
        "or no secret #{params["secret"]} there. Check the names."
    )
  end

  defp refused(conn, {:invalid, field, rule} = reason, params) do
    refuse(conn, :unprocessable_entity, :invalid, said(reason, params), %{
      fields: %{field => [rule]}
    })
  end

  defp refused(conn, {:in_use, deployments} = reason, params),
    do: refuse(conn, :conflict, :in_use, said(reason, params), %{deployments: deployments})

  defp refused(conn, :secrets_unavailable, params),
    do:
      refuse(conn, :service_unavailable, :secrets_unavailable, said(:secrets_unavailable, params))

  # #506: a refusal no clause above names, as one `Ehos.Secrets` may add later, would otherwise
  # raise with `params`, the value among them, in Bandit's report; it is answered as the store
  # not taking the change. Dialyzer sees the clauses above cover today's type, which is the point:
  # this one is for the next reason, so its "can never match" is silenced for this function alone.
  @dialyzer {:no_match, refused: 3}
  defp refused(conn, _reason, params), do: refused(conn, :secrets_unavailable, params)

  defp said(reason, params),
    do:
      ApplicationLive.Secrets.secret_refusal(
        reason,
        params["secret"],
        params["name"],
        where(params)
      )

  # A template's secrets are the application's, so its capability is held on the application.
  defp seen(%{"environment" => environment}, _application), do: "in environment #{environment}"
  defp seen(%{"template" => _template}, _application), do: "for ephemeral environments"

  defp held(%{"environment" => _environment}, _application), do: "there"
  defp held(%{"template" => _template}, application), do: "on #{application}"

  defp place(%{"environment" => environment}), do: "environment #{environment}"
  defp place(%{"template" => template}), do: "environment template #{template}"
end
