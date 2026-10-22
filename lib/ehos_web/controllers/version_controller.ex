defmodule EhosWeb.VersionController do
  @moduledoc """
  An application's versions, a review of one in an environment and its activation there, through
  EHOS's API (Stage 7, step 9, #340), for a caller `EhosWeb.Plugs.APIAuth` has authenticated. Each
  call goes through the function the application's page calls, which authorizes, decides and
  records (D-32, D-52), so the API is never wider than the console; `docs/versions-api.md`
  describes each one. Submitting a manifest is `EhosWeb.ManifestController`'s.

  An application and an environment are named by their names, a version by its digest. A refusal
  answers `{"error", "message"}` with `docs/refusals.md`'s code and the page's own sentence
  (`EhosWeb.ApplicationLive.refusal/1`).
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Applications
  alias Ehos.Applications.ManifestVersion
  alias EhosWeb.ApplicationLive

  @doc """
  The application's versions, newest first, each with its roles, and the environments where the
  caller may activate one, each with the version in force there.
  """
  def index(conn, %{"name" => name}) do
    case Applications.versions(conn.assigns.current_scope, name) do
      {:ok, application, overview} ->
        json(conn, %{
          application: application.name,
          versions: Enum.map(overview.versions, &version/1),
          environments: Enum.map(overview.environments, &listed_environment/1)
        })

      {:error, :forbidden} ->
        refuse(
          conn,
          :forbidden,
          :forbidden,
          "Reading #{name}'s versions needs ehos.application.register for it."
        )

      {:error, :no_application} ->
        no_application(conn, name)
    end
  end

  @doc "What activating the version in the environment would change, against what is in force."
  def review(conn, %{"name" => name, "digest" => digest} = params) do
    with {:ok, environment} <- environment(params),
         {:ok, review} <-
           Applications.review_named(conn.assigns.current_scope, name, digest, environment) do
      json(conn, %{review: reviewed(name, review)})
    else
      {:error, :invalid, message} -> refuse(conn, :unprocessable_entity, :invalid, message)
      {:error, reason} -> refused(conn, reason, name, "review")
    end
  end

  @doc """
  Puts the version in force in the environment, if the one in force there is still `replacing`,
  as the review showed it.
  """
  def activate(conn, %{"name" => name, "digest" => digest} = params) do
    with {:ok, environment} <- environment(params),
         {:ok, replacing} <- replacing(params),
         {:ok, in_force} <-
           Applications.activate_named(
             conn.assigns.current_scope,
             name,
             digest,
             environment,
             replacing
           ) do
      json(conn, %{
        in_force: %{
          application: name,
          environment: environment,
          version: digest,
          activated_at: in_force.activated_at
        }
      })
    else
      {:error, :invalid, message} -> refuse(conn, :unprocessable_entity, :invalid, message)
      {:error, :changed} -> changed(conn, params["environment"])
      {:error, :hosts_not_deployed} -> hosts_not_deployed(conn, params["environment"])
      {:error, :unknown_replacing} -> unknown_replacing(conn, name)
      {:error, reason} -> refused(conn, reason, name, "activate in #{params["environment"]}")
    end
  end

  defp environment(%{"environment" => environment})
       when is_binary(environment) and environment != "",
       do: {:ok, environment}

  defp environment(%{"environment" => _other}),
    do: {:error, :invalid, "environment must be an environment's name."}

  defp environment(_params), do: {:error, :invalid, "environment is required."}

  # Required, so an activation says what it replaces: the version in force as the review showed it.
  defp replacing(%{"replacing" => digest}) when is_binary(digest) or is_nil(digest),
    do: {:ok, digest}

  defp replacing(%{"replacing" => _other}),
    do: {:error, :invalid, "replacing must be a version's digest, or null."}

  defp replacing(_params),
    do:
      {:error, :invalid,
       "replacing is required: the digest of the version in force there, as the review showed " <>
         "it, or null for none."}

  defp version(%{version: %ManifestVersion{} = version, roles: roles, egress: egress}) do
    %{
      digest: version.digest,
      authority_digest: version.authority_digest,
      submitted_at: version.inserted_at,
      roles: Enum.map(roles, &role/1),
      egress: egress
    }
  end

  defp role(role),
    do: Map.take(role, [:name, :label, :capabilities, :may_grant])

  defp listed_environment(%{environment: environment, in_force: in_force}),
    do: %{name: environment.name, in_force: in_force && in_force.digest}

  defp reviewed(name, review) do
    %{
      application: name,
      environment: review.environment.name,
      version: review.version.digest,
      in_force: review.in_force && review.in_force.digest,
      authority: review.authority,
      diff: Applications.json_diff(review.diff),
      described: review.described,
      hosts_kept: review.hosts_kept
    }
  end

  defp no_application(conn, name),
    do: refuse(conn, :not_found, :not_found, "No application is named #{name}.")

  # Not `changed`: reviewing again would not change what was sent.
  defp unknown_replacing(conn, name),
    do:
      refuse(
        conn,
        :unprocessable_entity,
        :invalid,
        "replacing names no version of #{name}: give the whole digest of the version in force " <>
          "there, as the review shows it, or null for none."
      )

  defp changed(conn, environment),
    do: refuse(conn, :conflict, :changed, ApplicationLive.refusal({:changed, environment}))

  defp hosts_not_deployed(conn, environment) do
    refuse(
      conn,
      :conflict,
      :hosts_not_deployed,
      ApplicationLive.refusal({:hosts_not_deployed, environment})
    )
  end

  defp refused(conn, :forbidden, _name, action),
    do: refuse(conn, :forbidden, :forbidden, ApplicationLive.refusal({:forbidden, action}))

  defp refused(conn, :no_application, name, _action), do: no_application(conn, name)

  defp refused(conn, :not_its_environment, _name, _action) do
    refuse(
      conn,
      :conflict,
      :not_its_environment,
      ApplicationLive.refusal(:not_its_environment)
    )
  end

  defp refused(conn, :not_found, _name, _action),
    do: refuse(conn, :not_found, :not_found, ApplicationLive.refusal(:not_found))
end
