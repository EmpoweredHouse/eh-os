defmodule Ehos.Deployments.Serving do
  @moduledoc """
  The mapped domains an application's deployments serve in one environment (D-155), kept in
  `Ehos.Deployments.ServedDomains`:

  - `serve/3` sets the `spec.domains` the governance plane wants there, for `Ehos.Domains`;
  - `with_domains/2` is the spec a deployment is written with: its recorded spec, which stays as
    it was decided, with those domains;
  - `observed/3` keeps what the operator reported of them, for the deployments' poller;
  - `served/2` reads all three, `served_in/2` for several pages at once, and `all_served/0`
    everywhere, once a pass.

  A domain is written only beside the public entry it is mapped to: a deployment whose manifest no
  longer serves that entry publicly is written without it, so the operator does not refuse its
  spec.
  """

  import Ecto.Query, only: [from: 2]

  alias Ehos.Deployments.{Deployment, Reads, ServedDomains}
  alias Ehos.Repo

  @typedoc """
  One of the domains wanted, as JSON: `"entry"`, `"name"`, `"switched"` and `"removing"`, each
  given, as `spec.domains` has them; and `"lost"`, whether the governance plane found the DNS of
  a switched one no longer agrees, which only the addresses EHOS shows read.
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
  written there after it carries them. What the operator reported of a domain no longer among them
  is dropped, so a domain mapped again never inherits the old mapping's report. Runs under
  `lock/2`, in the caller's transaction where there is one, so it reads what `observed/3` last
  wrote.
  """
  @spec serve(Ecto.UUID.t(), Ecto.UUID.t(), [domain()]) :: :ok
  def serve(application_id, environment_id, domains) when is_list(domains) do
    {:ok, :ok} =
      Repo.transact(fn ->
        :ok = lock(application_id, environment_id)
        {:ok, served_now(application_id, environment_id, domains)}
      end)

    :ok
  end

  defp served_now(application_id, environment_id, domains) do
    before = served(application_id, environment_id)

    wanted = %{
      domains: domains,
      reported: kept(before.reported, domains),
      available: kept(before.available, domains)
    }

    # Ehos.Domains serves again after each DNS check: what it would write unchanged is not written.
    if wanted == before, do: :ok, else: write(application_id, environment_id, wanted)
  end

  defp write(application_id, environment_id, %{
         domains: domains,
         reported: reported,
         available: available
       }) do
    now = DateTime.utc_now()

    _row =
      Repo.insert!(
        %ServedDomains{
          application_id: application_id,
          environment_id: environment_id,
          domains: domains,
          reported: reported,
          available: available
        },
        on_conflict: [
          set: [domains: domains, reported: reported, available: available, updated_at: now]
        ],
        conflict_target: [:application_id, :environment_id]
      )

    :ok
  end

  @doc """
  Holds the mapped domains of `application_id` in `environment_id` until the transaction it runs
  in ends, so that two writers there, `serve/3` and `observed/3`, write one after the other, the
  second reading the first's. A caller that reads before `serve/3` takes it first.
  """
  @spec lock(Ecto.UUID.t(), Ecto.UUID.t()) :: :ok
  def lock(application_id, environment_id) do
    %{num_rows: 1} =
      Repo.query!("SELECT pg_advisory_xact_lock(hashtext($1))", [
        "served_domains:#{application_id}:#{environment_id}"
      ])

    :ok
  end

  @doc "What `serve/3` set there, and what `observed/3` kept: `none/0` for neither."
  @spec served(Ecto.UUID.t(), Ecto.UUID.t()) :: served()
  def served(application_id, environment_id) do
    case Repo.get_by(ServedDomains,
           application_id: application_id,
           environment_id: environment_id
         ) do
      nil -> none()
      row -> read(row)
    end
  end

  @doc """
  `served/2` of every application and environment that has a row, by application and environment
  id, in one query: the poller reads it once a pass rather than twice for each deployment in force.
  """
  @spec all_served() :: %{{Ecto.UUID.t(), Ecto.UUID.t()} => served()}
  def all_served do
    Map.new(Repo.all(ServedDomains), &{{&1.application_id, &1.environment_id}, read(&1)})
  end

  @doc """
  `served/2` of the applications `application_ids` in the environments `environment_ids` that have
  a row, by application and environment id, in one query: for the addresses of several pages.
  """
  @spec served_in([Ecto.UUID.t()], [Ecto.UUID.t()]) :: %{
          {Ecto.UUID.t(), Ecto.UUID.t()} => served()
        }
  def served_in(application_ids, environment_ids) do
    Repo.all(
      from s in ServedDomains,
        where: s.application_id in ^application_ids and s.environment_id in ^environment_ids
    )
    |> Map.new(&{{&1.application_id, &1.environment_id}, read(&1)})
  end

  @doc "What `served/2` gives where nothing was ever served."
  @spec none() :: served()
  def none, do: %{domains: [], reported: [], available: []}

  defp read(row), do: %{domains: row.domains, reported: row.reported, available: row.available}

  @doc """
  `spec`, the recorded spec of `deployment`, with the domains `serve/3` set for its application and
  environment whose entry the spec serves publicly, without `"lost"`, which is no field of the
  spec; without the key when there are none. `served`
  is what `served/2` gives there, read here when not given.
  """
  @spec with_domains(map(), Deployment.t()) :: map()
  def with_domains(spec, %Deployment{} = deployment),
    do:
      with_domains(spec, deployment, served(deployment.application_id, deployment.environment_id))

  @spec with_domains(map(), Deployment.t(), served()) :: map()
  def with_domains(spec, %Deployment{}, served) do
    public = Reads.public_entries(spec)

    domains =
      for domain <- served.domains, domain["entry"] in public, do: Map.delete(domain, "lost")

    if domains == [], do: Map.delete(spec, "domains"), else: Map.put(spec, "domains", domains)
  end

  @doc """
  Keeps what the `EhosDeployment` of `deployment`'s application and environment reports of its
  domains: `status.domains`, and the domains of `status.lastAvailable`, each only for a domain
  served there now and with only the fields EHOS reads, as the operator's status is not trusted to
  be small. Written only where a domain was ever served, as `served`, what `served/2` gave there
  this pass, says, and only when it changed. A missing object changes nothing. The caller takes
  the object only once its status is about a deployment of that application and environment.
  """
  @spec observed(Deployment.t(), map() | nil, served()) :: :ok
  def observed(_deployment, nil, _served), do: :ok

  # Nothing served there, nor kept: the common case, which needs no lock.
  def observed(_deployment, _object, %{domains: [], reported: [], available: []}), do: :ok

  def observed(%Deployment{} = deployment, object, _served) do
    {:ok, :ok} = Repo.transact(fn -> {:ok, kept_observed(deployment, object)} end)
    :ok
  end

  defp kept_observed(deployment, object) do
    :ok = lock(deployment.application_id, deployment.environment_id)
    status = object["status"] || %{}
    domains = served(deployment.application_id, deployment.environment_id).domains
    reported = kept(status["domains"], domains)
    available = kept(get_in(status, ["lastAvailable", "domains"]), domains)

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

  @doc """
  Whether `report`, one of what `observed/3` kept of `status.domains`, says its certificate is
  ready at `now`: cert-manager's Ready, and its expiry when it gives one, so a report kept from
  before the certificate expired is not. A `notAfter` that does not parse counts as expired.
  """
  @spec certified?(map(), DateTime.t()) :: boolean()
  def certified?(report, now) do
    certificate = report["certificate"] || %{}
    certificate["ready"] == "True" and unexpired?(certificate["notAfter"], now)
  end

  defp unexpired?(nil, _now), do: true

  defp unexpired?(not_after, now) do
    case DateTime.from_iso8601(not_after) do
      {:ok, at, _offset} -> DateTime.after?(at, now)
      {:error, _reason} -> false
    end
  end

  @reported_keys ["entry", "name", "switched", "removing", "canonical", "certificate"]
  @certificate_keys ["ready", "reason", "message", "notAfter", "failedIssuanceAttempts"]

  # The first item for each domain served, with the fields EHOS reads.
  defp kept(items, domains) when is_list(items) do
    for %{"entry" => entry, "name" => name} <- domains,
        item = Enum.find(items, &match?(%{"entry" => ^entry, "name" => ^name}, &1)),
        do: trimmed(item)
  end

  defp kept(_items, _domains), do: []

  defp trimmed(item) do
    item = Map.take(item, @reported_keys)

    case item["certificate"] do
      %{} = certificate -> Map.put(item, "certificate", Map.take(certificate, @certificate_keys))
      _other -> Map.delete(item, "certificate")
    end
  end
end
