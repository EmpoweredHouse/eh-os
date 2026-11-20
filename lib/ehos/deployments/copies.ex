defmodule Ehos.Deployments.Copies do
  @moduledoc false

  # D-188, rules 3 and 4: the utility services an application's deployment to a pull request
  # preview copies there, each from the build in force in the production environment its
  # template's service entry names, with the service agreement that lets the application call it.
  # Decided inside the application's deployment, under the environment's lock, so a copy that cannot
  # be made refuses it. Its callers name Ehos.Deployments.

  import Ecto.Query, only: [from: 2]

  alias Ehos.Accounts.Person
  alias Ehos.Applications
  alias Ehos.Applications.{Application, EhosYaml, Manifest}
  alias Ehos.Authority
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.{Environment, TemplateServiceEntry}
  alias Ehos.Repo
  alias Ehos.Services.Agreement
  alias Ehos.TemplateEntries

  @deploy "ehos.application.deploy"
  @in_force Deployment.in_force()

  @enforce_keys [:entry, :service, :setter, :from, :parsed, :there?]
  defstruct [:entry, :service, :setter, :from, :parsed, :there?, secrets: []]

  @typedoc """
  One copy: the entry that names it, its service, the entry's setter, the deployment in force in
  the source it is made from and that deployment's manifest parsed, and whether that build is in
  force in the preview already. `secrets` are those it resolved there.
  """
  @type t :: %__MODULE__{
          entry: TemplateServiceEntry.t(),
          service: Application.t(),
          setter: Person.t(),
          from: Deployment.t(),
          parsed: Manifest.parsed(),
          there?: boolean(),
          secrets: list()
        }

  @doc """
  The service entries of the preview's template for the application that owns it, with each
  service's row locked, in the order of their ids. Taken before the application's row, since no
  decision takes an application's row and then a service's (`Ehos.Services.Agreements`). None
  where the environment is no preview made from a template, or was made without its entries
  (D-161, rule 8).
  """
  @spec locked(Environment.t()) :: [TemplateServiceEntry.t()]
  def locked(%Environment{
        type: :ephemeral,
        template_id: template_id,
        application_id: application_id,
        template_entries: true
      })
      when is_binary(template_id) and is_binary(application_id) do
    entries = TemplateEntries.service_entries_for_copies(template_id, application_id)
    _locked = for entry <- entries, do: Applications.lock_application(entry.service_id)
    entries
  end

  def locked(%Environment{}), do: []

  @doc """
  Of `entries`, the copies the version `runtime` of the application brings into `environment`:
  those whose service it asks for in `needs.services`, whose setter still holds
  `ehos.application.deploy` over the service, whose source has a deployment of the service in
  force, and whose hosts the application's side agreed to where the service names any. Any other
  entry is passed over: step 3 of the plan records why.
  """
  @spec wanted([TemplateServiceEntry.t()], EhosYaml.t(), Environment.t()) :: [t()]
  def wanted([], _runtime, _environment), do: []

  def wanted(entries, %EhosYaml{services: services}, environment) do
    asked = MapSet.new(services, & &1.name)

    for entry <- entries,
        MapSet.member?(asked, entry.service.name),
        %__MODULE__{} = copy <- [copy(entry, environment)],
        do: copy
  end

  defp copy(entry, environment) do
    with %Person{} = setter <- setter(entry),
         %Deployment{} = from <- in_force(entry.service_id, entry.source_id),
         true <- hosts_agreed?(entry) do
      {:ok, parsed} = Manifest.parse(from.manifest_version.canonical)

      %__MODULE__{
        entry: entry,
        service: entry.service,
        setter: setter,
        from: from,
        parsed: parsed,
        there?: there?(from, entry.service_id, environment)
      }
    else
      _passed_over -> nil
    end
  end

  # D-188, rule 2: the entry keeps its setter, whose authority is checked again at use.
  defp setter(%TemplateServiceEntry{set_by_id: id, service_id: service_id}) do
    with %Person{} = person <- Repo.get(Person, id),
         true <- Authority.allowed?(person, @deploy, {:application, service_id}) do
      person
    else
      _lost -> nil
    end
  end

  defp in_force(service_id, environment_id),
    do:
      Repo.one(
        from d in Deployment,
          where:
            d.application_id == ^service_id and d.environment_id == ^environment_id and
              d.state in @in_force,
          order_by: [desc: d.inserted_at, desc: d.id],
          limit: 1,
          preload: :manifest_version
      )

  # Every host the source's version names now is one the application's side agreed to; none named
  # needs no agreement.
  defp hosts_agreed?(entry) do
    case hosts(entry) do
      [] -> true
      hosts -> not is_nil(entry.application_agreed_at) and hosts -- entry.application_hosts == []
    end
  end

  defp hosts(entry) do
    pair = {entry.service_id, entry.source_id}
    Map.get(Applications.egress_in_force([pair]), pair, [])
  end

  defp there?(from, service_id, environment) do
    case in_force(service_id, environment.id) do
      %Deployment{image_digest: image, manifest_digest: manifest} ->
        image == from.image_digest and manifest == from.manifest_digest

      nil ->
        false
    end
  end

  @doc "The copies in `environment_id` whose objects are not written yet."
  @spec pending(Ecto.UUID.t()) :: [Deployment.t()]
  def pending(environment_id),
    do:
      Repo.all(
        from d in Deployment,
          where:
            d.environment_id == ^environment_id and not is_nil(d.from_template_id) and
              d.state == :pending
      )

  @doc "The copies not yet in the preview, each as `Ehos.Deployments.Fit.roomy/2` counts it."
  @spec workloads([t()]) :: [{Application.t(), EhosYaml.t()}]
  def workloads(copies),
    do: for(%{there?: false} = copy <- copies, do: {copy.service, copy.parsed.manifest.runtime})

  @doc """
  Gives the service agreement that `caller` may call the copy's service in `environment`, with
  the template as its origin, the entry's setter as who agreed, and the application's side the
  entry holds where the service names hosts (D-188, rule 3). One given and still held is kept as
  it is; one withdrawn is given again.
  """
  @spec agreed(t(), Application.t(), Environment.t()) :: :ok
  def agreed(copy, caller, environment) do
    now = DateTime.utc_now()
    side = application_side(copy.entry)

    given =
      Map.merge(
        %{
          agreed_by_id: copy.setter.id,
          inserted_at: now,
          from_template_id: environment.template_id
        },
        side
      )

    {_count, _} =
      Repo.insert_all(
        Agreement,
        [
          Map.merge(given, %{
            id: Ecto.UUID.generate(),
            service_id: copy.service.id,
            application_id: caller.id,
            environment_id: environment.id
          })
        ],
        on_conflict:
          from(g in Agreement,
            where: not is_nil(g.withdrawn_at),
            update: [set: ^[{:withdrawn_at, nil} | Map.to_list(given)]]
          ),
        conflict_target: [:service_id, :application_id, :environment_id]
      )

    :ok
  end

  defp application_side(%TemplateServiceEntry{application_agreed_at: nil}),
    do: %{application_agreed_by_id: nil, application_agreed_at: nil, application_hosts: []}

  defp application_side(entry),
    do: %{
      application_agreed_by_id: entry.application_agreed_by_id,
      application_agreed_at: entry.application_agreed_at,
      application_hosts: entry.application_hosts
    }
end
