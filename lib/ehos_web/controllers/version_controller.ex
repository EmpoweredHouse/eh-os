defmodule EhosWeb.VersionController do
  @moduledoc """
  An application's versions and a review of one in an environment, through EHOS's API (Stage 7,
  step 9, #340), for a caller `EhosWeb.Plugs.APIAuth` has authenticated. The listing is what the
  application page's Roles tab shows; the review compares a version with the one in force, which
  only a deployment changes (D-154). Each call goes through `Ehos.Applications`, which authorizes,
  decides and records (D-32, D-52); `docs/versions-api.md` describes each one. Submitting a
  manifest is `EhosWeb.ManifestController`'s.

  An application and an environment are named by their names, a version by its digest. A refusal
  answers `{"error", "message"}` with `docs/refusals.md`'s code and the sentence of `refusal/1`.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Applications
  alias Ehos.Applications.ManifestVersion

  @doc """
  The application's versions, newest first, each with its roles, and the environments where the
  caller may review one, each with the version in force there.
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

  @doc "What the version changes against the version in force in the environment."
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
  Refuses every request, `deployment_required`, and changes nothing: only a deployment puts a
  version in force, in production a promotion's (D-154). The route stays one release so that a
  script that still calls it is told what to do instead; the release after removes it.
  """
  def activate(conn, _params),
    do: refuse(conn, :gone, :deployment_required, deployment_required())

  @doc "What the retired activation route answers (`docs/refusals.md`)."
  @spec deployment_required() :: String.t()
  def deployment_required,
    do:
      "A person cannot put a version of the roles in force. Deploy the version with " <>
        "ehosctl deploy. In production, ask for a promotion of a candidate."

  defp environment(%{"environment" => environment})
       when is_binary(environment) and environment != "",
       do: {:ok, environment}

  defp environment(%{"environment" => _other}),
    do: {:error, :invalid, "environment must be an environment's name."}

  defp environment(_params), do: {:error, :invalid, "environment is required."}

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
      described: review.described
    }
  end

  defp no_application(conn, name),
    do: refuse(conn, :not_found, :not_found, "No application is named #{name}.")

  defp refused(conn, :forbidden, _name, action),
    do: refuse(conn, :forbidden, :forbidden, refusal({:forbidden, action}))

  defp refused(conn, :no_application, name, _action), do: no_application(conn, name)

  defp refused(conn, :not_its_environment, _name, _action) do
    refuse(
      conn,
      :conflict,
      :not_its_environment,
      refusal(:not_its_environment)
    )
  end

  defp refused(conn, :not_found, _name, _action),
    do: refuse(conn, :not_found, :not_found, refusal(:not_found))

  @doc """
  The sentence for a refused review of a version (`docs/refusals.md`). `action` is what was
  refused, "review".
  """
  @spec refusal(:not_found | :not_its_environment | {:forbidden, String.t()}) :: String.t()
  def refusal(:not_found), do: "That version or environment does not exist."

  def refusal(:not_its_environment),
    do:
      "That environment is an ephemeral one of another application, which alone is put in " <>
        "force there."

  def refusal({:forbidden, action}), do: "To #{action} needs ehos.application.register there."
end
