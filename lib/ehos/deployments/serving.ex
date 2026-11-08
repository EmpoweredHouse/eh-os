defmodule Ehos.Deployments.Serving do
  @moduledoc """
  The mapped domains an application's deployments serve in one environment (D-155; #1371), kept in
  `Ehos.Deployments.ServedDomains`:

  - `serve/3` sets the `spec.domains` the governance plane wants there, for `Ehos.Domains`;
  - `with_domains/2` is the spec a deployment is written with: its recorded spec, which stays as
    it was decided, with those domains;
  - `observed/2` keeps what the operator reported of them, for the deployments' poller;
  - `served/2` reads all three.

  A domain is written only beside the public entry it is mapped to: a deployment whose manifest no
  longer serves that entry publicly is written without it, so the operator does not refuse its
  spec.
  """

  import Ecto.Query, only: [from: 2]

  alias Ehos.Deployments.{Deployment, ServedDomains}
  alias Ehos.Repo

  @typedoc """
  One of `spec.domains`, as JSON: `"entry"`, `"name"`, `"switched"` and `"removing"`, each given.
  """
  @type domain :: %{String.t() => String.t() | boolean()}

  @typedoc """
  The domains wanted there, what `status.domains` last said of them, and the domains of the last
  spec whose rollout completed.
  """
  @type served :: %{domains: [domain()], reported: [map()], available: [map()]}

  @doc """
  Sets the domains the deployments of `application_id` in `environment_id` are written with. The
  poller writes the deployment in force again with them on its next pass, and each deployment
  written there after it carries them.
  """
  @spec serve(Ecto.UUID.t(), Ecto.UUID.t(), [domain()]) :: :ok
  def serve(application_id, environment_id, domains) when is_list(domains) do
    now = DateTime.utc_now()

    _row =
      Repo.insert!(
        %ServedDomains{
          application_id: application_id,
          environment_id: environment_id,
          domains: domains
        },
        on_conflict: [set: [domains: domains, updated_at: now]],
        conflict_target: [:application_id, :environment_id]
      )

    :ok
  end

  @doc "What `serve/3` set there, and what `observed/2` kept: empty lists for neither."
  @spec served(Ecto.UUID.t(), Ecto.UUID.t()) :: served()
  def served(application_id, environment_id) do
    case Repo.get_by(ServedDomains, application_id: application_id, environment_id: environment_id) do
      nil -> %{domains: [], reported: [], available: []}
      row -> %{domains: row.domains, reported: row.reported, available: row.available}
    end
  end

  @doc """
  `spec`, the recorded spec of `deployment`, with the domains `serve/3` set for its application and
  environment whose entry the spec serves publicly; without the key when there are none.
  """
  @spec with_domains(map(), Deployment.t()) :: map()
  def with_domains(spec, %Deployment{} = deployment) do
    public = for %{"name" => name, "public" => true} <- spec["serves"] || [], do: name

    domains =
      for domain <- served(deployment.application_id, deployment.environment_id).domains,
          domain["entry"] in public,
          do: domain

    if domains == [], do: Map.delete(spec, "domains"), else: Map.put(spec, "domains", domains)
  end

  @doc """
  Keeps what the `EhosDeployment` of `deployment`'s application and environment reports of its
  domains: `status.domains`, and the domains of `status.lastAvailable`. Written only where a
  domain was ever served, and only when it changed. A missing object changes nothing.
  """
  @spec observed(Deployment.t(), map() | nil) :: :ok
  def observed(_deployment, nil), do: :ok

  def observed(%Deployment{} = deployment, object) do
    status = object["status"] || %{}
    reported = maps(status["domains"])
    available = maps(get_in(status, ["lastAvailable", "domains"]))

    {_count, _rows} =
      Repo.update_all(
        from(s in ServedDomains,
          where:
            s.application_id == ^deployment.application_id and
              s.environment_id == ^deployment.environment_id and
              (s.reported != type(^reported, {:array, :map}) or
                 s.available != type(^available, {:array, :map}))
        ),
        set: [reported: reported, available: available, updated_at: DateTime.utc_now()]
      )

    :ok
  end

  defp maps(items) when is_list(items), do: Enum.filter(items, &is_map/1)
  defp maps(_items), do: []
end
