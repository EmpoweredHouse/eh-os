defmodule Ehos.Deployments.Copies do
  @moduledoc false

  # D-188, rules 3 and 4: the utility services an application's deployment to a pull request
  # preview copies there, each from the build active in the production environment its template's
  # service entry names, with the service agreement that lets the application call it. Decided
  # inside the application's deployment, under the environment's lock, so a copy that cannot be
  # made refuses it. Its callers name Ehos.Deployments.

  import Ecto.Query, only: [from: 2]

  alias Ehos.Accounts
  alias Ehos.Accounts.Person
  alias Ehos.Applications
  alias Ehos.Applications.{Application, EhosYaml, Manifest, ManifestVersion}
  alias Ehos.Authority
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.{Environment, TemplateServiceEntry}
  alias Ehos.Repo
  alias Ehos.Services.Agreements
  alias Ehos.TemplateEntries

  @deploy "ehos.application.deploy"
  @approve "ehos.release.approve"
  @in_force Deployment.in_force()

  @enforce_keys [:entry, :service, :setter, :from, :parsed, :hosts, :there?]
  defstruct [:entry, :service, :setter, :from, :parsed, :hosts, :there?, secrets: []]

  @typedoc """
  One copy: the entry that names it, its service, the entry's service-side setter, the deployment
  active in the source it is made from and that deployment's manifest parsed, the hosts outside
  that version names, and whether that build is in force in the preview already. `secrets` are
  those it resolved there.
  """
  @type t :: %__MODULE__{
          entry: TemplateServiceEntry.t(),
          service: Application.t(),
          setter: Person.t(),
          from: Deployment.t(),
          parsed: Manifest.parsed(),
          hosts: [String.t()],
          there?: boolean(),
          secrets: list()
        }

  @doc """
  The service entries of the preview's template for the application that owns it whose services
  the version `runtime` asks for in `needs.services`, with the template's row held shared and each
  service's row locked, in the order of their ids. Taken before the application's row, since no
  decision takes an application's row and then a service's (`Ehos.Services.Agreements`); a service
  the version does not ask for is not locked, so its own decisions do not wait. None where the
  environment is no preview made from a template, or was made without its entries (D-161, rule 8).
  """
  @spec locked(Environment.t(), EhosYaml.t()) :: [TemplateServiceEntry.t()]
  def locked(
        %Environment{
          type: :ephemeral,
          template_id: template_id,
          application_id: application_id,
          template_entries: true
        },
        %EhosYaml{services: services}
      )
      when is_binary(template_id) and is_binary(application_id) do
    asked = MapSet.new(services, & &1.name)

    entries =
      for entry <- TemplateEntries.service_entries_for_copies(template_id, application_id),
          MapSet.member?(asked, entry.service.name),
          do: entry

    _locked = for entry <- entries, do: Applications.lock_application(entry.service_id)
    entries
  end

  def locked(%Environment{}, %EhosYaml{}), do: []

  @doc """
  Of `entries`, the copies `environment` gets: those whose service-side setter still holds
  `ehos.application.deploy` over the service, whose source has a deployment of the service
  active, whose version needs no database, and, where that version names hosts outside, whose
  application's side agreed to each of those hosts and its setter still holds
  `ehos.release.approve` over the application. Any other entry is passed over: step 3 of the plan
  records why.
  """
  @spec wanted([TemplateServiceEntry.t()], Environment.t()) :: [t()]
  def wanted(entries, environment) do
    for entry <- entries, %__MODULE__{} = copy <- [copy(entry, environment)], do: copy
  end

  defp copy(entry, environment) do
    with %Person{} = setter <- holding(entry.set_by_id, @deploy, entry.service_id),
         %Deployment{} = from <- active(entry.service_id, entry.source_id),
         {:ok, parsed} <- Manifest.parse(from.manifest_version.canonical),
         # A utility service with data of its own in a preview is not designed (D-188).
         %EhosYaml{database: nil} <- parsed.manifest.runtime,
         hosts = hosts(from.manifest_version),
         true <- application_side?(entry, hosts) do
      %__MODULE__{
        entry: entry,
        service: entry.service,
        setter: setter,
        from: from,
        parsed: parsed,
        hosts: hosts,
        there?: there?(from, entry.service_id, environment)
      }
    else
      _passed_over -> nil
    end
  end

  # D-188, rule 2: the entry keeps each setter, whose authority is checked again at use.
  defp holding(person_id, capability, application_id) do
    with %Person{} = person <- Accounts.get_person(person_id),
         true <- Authority.allowed?(person, capability, {:application, application_id}) do
      person
    else
      _lost -> nil
    end
  end

  # The build active there, as `Ehos.Deployments.Checks` counts a service in production (#1706):
  # one being rolled out may still fail.
  defp active(service_id, environment_id),
    do:
      Repo.one(
        from d in Deployment,
          where:
            d.application_id == ^service_id and d.environment_id == ^environment_id and
              d.state == :active,
          order_by: [desc: d.inserted_at, desc: d.id],
          limit: 1,
          preload: :manifest_version
      )

  defp hosts(%ManifestVersion{} = version),
    do: version |> ManifestVersion.authority() |> Applications.egress() |> Enum.sort()

  # Where the copied version names hosts, the application's side agreed to each of them, as
  # `Ehos.TemplateEntries` counts the entry agreed: a host the source dropped keeps it agreed, and
  # the agreement given names only the hosts the copy names. Its setter must still hold the right.
  defp application_side?(_entry, []), do: true

  defp application_side?(%TemplateServiceEntry{application_agreed_at: nil}, _hosts), do: false

  defp application_side?(entry, hosts) do
    hosts -- entry.application_hosts == [] and
      holding(entry.application_agreed_by_id, @approve, entry.application_id) != nil
  end

  defp there?(from, service_id, environment) do
    case in_force(service_id, environment.id) do
      %Deployment{image_digest: image, manifest_digest: manifest} ->
        image == from.image_digest and manifest == from.manifest_digest

      nil ->
        false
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
          limit: 1
      )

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
  The service agreements of `caller` in `environment`: one for each copy, given from the template
  as it is now, and those the template gave before for a service that is not copied now withdrawn
  (`Ehos.Services.Agreements`): the ids of the services whose agreements it withdrew.
  """
  @spec agreed([t()], Application.t(), Environment.t()) :: [Ecto.UUID.t()]
  def agreed(copies, caller, environment) do
    for copy <- copies do
      :ok =
        Agreements.given_from_template(
          Map.merge(
            %{
              service_id: copy.service.id,
              agreed_by_id: copy.setter.id,
              from_template_id: environment.template_id
            },
            application_side(copy)
          ),
          caller,
          environment
        )
    end

    Agreements.withdrawn_from_template(caller, environment, Enum.map(copies, & &1.service.id))
  end

  defp application_side(%__MODULE__{hosts: []}),
    do: %{application_agreed_by_id: nil, application_agreed_at: nil, application_hosts: []}

  defp application_side(%__MODULE__{entry: entry, hosts: hosts}),
    do: %{
      application_agreed_by_id: entry.application_agreed_by_id,
      application_agreed_at: entry.application_agreed_at,
      application_hosts: hosts
    }
end
