defmodule Ehos.TemplateEntries.ServiceEntries do
  @moduledoc """
  The service entries of an environment template (D-188, rules 1 and 2): for one application, a
  utility service it may call, and a production environment, the source, whose version in force of
  the service its ephemeral environments made from the template get a copy of.

  - **The service's side** sets and removes an entry: a person who holds `ehos.application.deploy`
    over the service, at its scope or the whole platform. `ehos.environment.manage` is not enough.
  - **The application's side**, needed only where the service's version in force in the source
    names hosts outside the installation: a person who holds `ehos.release.approve` over the
    application, at its scope or the whole platform, agrees to the hosts they were shown, which
    the entry keeps. The agreement covers builds no person reviewed, since a pipeline makes most
    previews.

  Each change is a decision, recorded allowed, or refused up to D-169's bound, with the setter on
  the entry. Each function takes the names EHOS's API takes. A name that names nothing is told apart
  from a refusal only to someone who holds the capability where it would be.
  """

  import Ecto.Query, warn: false
  import Ehos.TemplateEntries.Decision

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Authority
  alias Ehos.Environments
  alias Ehos.Environments.{Environment, Template, TemplateServiceEntry}
  alias Ehos.Principals
  alias Ehos.Repo

  @deploy "ehos.application.deploy"
  @approve "ehos.release.approve"
  @read "environment_template.read_entries"

  @typedoc "Why a change or a read was refused; recorded up to D-169's bound."
  @type refusal ::
          :forbidden
          | :not_found
          | :not_a_person
          | :not_a_service
          | :not_a_caller
          | :not_production
          | :no_hosts
          | :hosts_changed

  @typedoc """
  The application's side of an entry: `:not_needed` where the service's version in force in the
  source names no host, `:agreed` where the side agreed to every host it names, and `:waiting`
  otherwise. An entry `:waiting` copies nothing (D-188, rule 3).
  """
  @type application_side :: :not_needed | :agreed | :waiting

  @typedoc """
  A service entry as it is listed: the entry, the names of its service and source, who set each
  side, the hosts the service's version in force in the source names now, and the application's
  side against those hosts.
  """
  @type listed :: %{
          entry: TemplateServiceEntry.t(),
          service: String.t(),
          source: String.t(),
          set_by: String.t() | nil,
          application_agreed_by: String.t() | nil,
          hosts: [String.t()],
          application_side: application_side()
        }

  @doc """
  The service entries `template` holds for `application`, in the order of the service's name. A
  person who holds `ehos.application.deploy` or `ehos.release.approve` over the application reads
  each; one who holds only `ehos.application.deploy` over a service reads the entries for the
  services they may deploy, and is refused where there is none.
  """
  @spec list(Scope.t() | nil, String.t(), String.t()) ::
          {:ok, [listed()]} | {:error, :forbidden | :not_found}
  def list(scope, application, template) do
    given = given(%{"application" => application, "template" => template})

    with {:ok, app, template} <- found(scope, application, template, given),
         {:ok, entries} <- readable(scope, app, entries(app, template), given) do
      {:ok, listed(entries)}
    end
  end

  @doc """
  Sets the service entry on `template` for `application` and the utility service `service`, with
  the production environment `source`, as a decision of `scope`, who needs
  `ehos.application.deploy` over the service. An entry already there takes the new source and
  setter; where the source changes, its application's side is cleared, since the hosts it agreed
  to were another environment's.

  Refused, and recorded up to D-169's bound: `:not_a_service` when `service` is not a utility
  service; `:not_a_caller` when `application` is one; `:not_production` when `source` is not a
  production environment, or is none.
  """
  @spec set(Scope.t() | nil, String.t(), String.t(), String.t(), String.t()) ::
          {:ok, listed()} | {:error, refusal()}
  def set(scope, application, template, service, source) do
    action = "environment_template.set_service_entry"

    given =
      given(%{
        "application" => application,
        "template" => template,
        "service" => service,
        "source" => source
      })

    with {:ok, app, template, service} <-
           found(scope, {application, template, service}, given, action, :service),
         entry = [capability: @deploy, scope: {:application, service.id}, details: given],
         :ok <- may_decide(scope, @deploy, {:application, service.id}, action, entry) do
      decide(scope, action, entry, fn -> set_decided(scope, app, template, service, source) end)
    end
  end

  defp set_decided(scope, app, template, service, source) do
    with {:ok, setter} <- allowed(scope, @deploy, {:application, service.id}),
         :ok <- utility_service(service),
         :ok <- caller(app),
         {:ok, source} <- production(source),
         {:ok, locked} <- lock_template(template) do
      entry = entry_set(locked, app, service, source, setter)
      [listed] = listed([%{entry | service: service, source: source}])

      {:ok, listed,
       details: Map.merge(details(app, locked, service, source), %{"hosts" => listed.hosts})}
    end
  end

  @doc """
  Removes the service entry on `template` for `application` and `service`, as a decision of
  `scope`, who needs `ehos.application.deploy` over the service. A copy already in an ephemeral
  environment stays until the application's next deployment there (D-188, rule 6). Refused, and
  recorded up to D-169's bound, as `:not_found` when the template holds no such entry.
  """
  @spec remove(Scope.t() | nil, String.t(), String.t(), String.t()) ::
          {:ok, TemplateServiceEntry.t()} | {:error, refusal()}
  def remove(scope, application, template, service) do
    action = "environment_template.remove_service_entry"

    given =
      given(%{"application" => application, "template" => template, "service" => service})

    with {:ok, app, template, service} <-
           found(scope, {application, template, service}, given, action, :service),
         entry = [capability: @deploy, scope: {:application, service.id}, details: given],
         :ok <- may_decide(scope, @deploy, {:application, service.id}, action, entry) do
      decide(scope, action, entry, fn ->
        with {:ok, _setter} <- allowed(scope, @deploy, {:application, service.id}),
             {:ok, locked} <- lock_template(template),
             {:ok, entry} <- held(locked, app, service) do
          source = Repo.get!(Environment, entry.source_id)
          {:ok, Repo.delete!(entry), details: details(app, locked, service, source)}
        end
      end)
    end
  end

  @doc """
  Gives the application's side of the service entry on `template` for `application` and
  `service`, as a decision of `scope`, who needs `ehos.release.approve` over the application:
  that what the application's previews send the copy may reach `shown`, the hosts the person was
  shown, each `host:port`, which are those the service's version in force in the source names. The
  entry and the audit record keep them.

  Refused, and recorded up to D-169's bound: `:not_found` when the template holds no such entry;
  `:no_hosts` when the service's version in force in the source names no host, so the service's
  side alone is enough; `:hosts_changed` when `shown` are not those hosts.
  """
  @spec agree(Scope.t() | nil, String.t(), String.t(), String.t(), term()) ::
          {:ok, listed()} | {:error, refusal()}
  def agree(scope, application, template, service, shown) do
    action = "environment_template.agree_service_entry"

    given =
      given(%{
        "application" => application,
        "template" => template,
        "service" => service,
        "hosts" => shown
      })

    with {:ok, app, template, service} <-
           found(scope, {application, template, service}, given, action, :application),
         entry = [capability: @approve, scope: {:application, app.id}, details: given],
         :ok <- may_decide(scope, @approve, {:application, app.id}, action, entry) do
      decide(scope, action, entry, fn ->
        agree_decided(scope, app, template, service, shown)
      end)
    end
  end

  defp agree_decided(scope, app, template, service, shown) do
    with {:ok, person} <- allowed(scope, @approve, {:application, app.id}),
         {:ok, locked} <- lock_template(template),
         {:ok, entry} <- held(locked, app, service),
         {:ok, hosts} <- named_hosts(entry),
         :ok <- as_shown(shown, hosts) do
      agreed =
        entry
        |> Ecto.Changeset.change(
          application_agreed_by_id: person.id,
          application_agreed_at: DateTime.utc_now(),
          application_hosts: Enum.sort(hosts)
        )
        |> Repo.update!()

      source = Repo.get!(Environment, entry.source_id)
      [listed] = listed([%{agreed | service: service, source: source}])

      {:ok, listed,
       details: Map.merge(details(app, locked, service, source), %{"hosts" => listed.hosts})}
    end
  end

  @doc """
  Withdraws the application's side of the service entry on `template` for `application` and
  `service`, as a decision of `scope`, who needs `ehos.release.approve` over the application. The
  service's side stays. Refused, and recorded up to D-169's bound, as `:not_found` when the
  template holds no such entry, or the application's side is not given.
  """
  @spec withdraw(Scope.t() | nil, String.t(), String.t(), String.t()) ::
          {:ok, listed()} | {:error, refusal()}
  def withdraw(scope, application, template, service) do
    action = "environment_template.withdraw_service_entry"

    given =
      given(%{"application" => application, "template" => template, "service" => service})

    with {:ok, app, template, service} <-
           found(scope, {application, template, service}, given, action, :application),
         entry = [capability: @approve, scope: {:application, app.id}, details: given],
         :ok <- may_decide(scope, @approve, {:application, app.id}, action, entry) do
      decide(scope, action, entry, fn ->
        with {:ok, _person} <- allowed(scope, @approve, {:application, app.id}),
             {:ok, locked} <- lock_template(template),
             {:ok, %{application_agreed_at: %DateTime{}} = entry} <- held(locked, app, service) do
          withdrawn =
            entry
            |> Ecto.Changeset.change(
              application_agreed_by_id: nil,
              application_agreed_at: nil,
              application_hosts: []
            )
            |> Repo.update!()

          source = Repo.get!(Environment, entry.source_id)
          [listed] = listed([%{withdrawn | service: service, source: source}])
          {:ok, listed, details: details(app, locked, service, source)}
        else
          {:ok, _not_given} -> {:error, :not_found}
          refused -> refused
        end
      end)
    end
  end

  # D-188, rule 1: a utility service, called by an application that is not one.
  defp utility_service(%Application{kind: :service}), do: :ok
  defp utility_service(_application), do: {:error, :not_a_service}

  defp caller(%Application{kind: :application}), do: :ok
  defp caller(_service), do: {:error, :not_a_caller}

  defp production(name) when is_binary(name) do
    case Repo.one(from e in Environments.current(), where: e.name == ^name) do
      %Environment{type: :production} = source -> {:ok, source}
      _ephemeral_or_none -> {:error, :not_production}
    end
  end

  defp production(_name), do: {:error, :not_production}

  # Under the template's lock, so two setters of the same entry take turns.
  defp entry_set(template, app, service, source, setter) do
    case Repo.get_by(TemplateServiceEntry,
           template_id: template.id,
           application_id: app.id,
           service_id: service.id
         ) do
      nil ->
        Repo.insert!(%TemplateServiceEntry{
          template_id: template.id,
          application_id: app.id,
          service_id: service.id,
          source_id: source.id,
          set_by_id: setter.id
        })

      %TemplateServiceEntry{source_id: same} = entry when same == source.id ->
        Repo.update!(Ecto.Changeset.change(entry, set_by_id: setter.id))

      entry ->
        entry
        |> Ecto.Changeset.change(
          source_id: source.id,
          set_by_id: setter.id,
          application_agreed_by_id: nil,
          application_agreed_at: nil,
          application_hosts: []
        )
        |> Repo.update!()
    end
  end

  defp held(template, app, service) do
    case Repo.get_by(TemplateServiceEntry,
           template_id: template.id,
           application_id: app.id,
           service_id: service.id
         ) do
      nil -> {:error, :not_found}
      entry -> {:ok, entry}
    end
  end

  # The hosts a person agrees to are those they were shown, in any order. A version names at most
  # 32 hosts, so a longer list is refused before it is compared.
  defp as_shown(shown, hosts) do
    if is_list(shown) and length(shown) <= 32 and MapSet.new(shown) == MapSet.new(hosts),
      do: :ok,
      else: {:error, :hosts_changed}
  end

  defp named_hosts(entry) do
    case hosts_in_force(entry) do
      [_ | _] = hosts -> {:ok, hosts}
      _none -> {:error, :no_hosts}
    end
  end

  defp hosts_in_force(%TemplateServiceEntry{service_id: service_id, source_id: source_id}),
    do: Map.get(Applications.egress_in_force([{service_id, source_id}]), {service_id, source_id})

  defp entries(app, template),
    do:
      Repo.all(
        from e in TemplateServiceEntry,
          join: s in assoc(e, :service),
          where: e.template_id == ^template.id and e.application_id == ^app.id,
          order_by: s.name,
          preload: [service: s, source: []]
      )

  # The application's people read every entry; a service's deployer, those of their services.
  defp readable(scope, app, entries, given) do
    person = principal(scope)
    at = {:application, app.id}

    if Authority.allowed?(person, @deploy, at) or Authority.allowed?(person, @approve, at) do
      {:ok, entries}
    else
      case Enum.filter(entries, &deploys?(person, &1.service_id)) do
        [] -> refused(scope, @read, capability: @deploy, scope: at, details: given)
        theirs -> {:ok, theirs}
      end
    end
  end

  defp deploys?(person, service_id),
    do: Authority.allowed?(person, @deploy, {:application, service_id})

  defp listed([]), do: []

  defp listed(entries) do
    hosts = entries |> Enum.map(&{&1.service_id, &1.source_id}) |> Applications.egress_in_force()

    labels =
      entries
      |> Enum.flat_map(&[&1.set_by_id, &1.application_agreed_by_id])
      |> Enum.reject(&is_nil/1)
      |> Principals.labels()

    for entry <- entries do
      in_force = Map.get(hosts, {entry.service_id, entry.source_id}, [])

      %{
        entry: entry,
        service: entry.service.name,
        source: entry.source.name,
        set_by: get_in(labels, [entry.set_by_id, :label]),
        application_agreed_by: get_in(labels, [entry.application_agreed_by_id, :label]),
        hosts: Enum.sort(in_force),
        application_side: application_side(entry, in_force)
      }
    end
  end

  @doc false
  @spec application_side(TemplateServiceEntry.t(), [String.t()]) :: application_side()
  def application_side(_entry, []), do: :not_needed

  def application_side(%TemplateServiceEntry{application_agreed_at: %DateTime{}} = entry, hosts),
    do: if(Enum.all?(hosts, &(&1 in entry.application_hosts)), do: :agreed, else: :waiting)

  def application_side(_entry, _hosts), do: :waiting

  # The application and the template, for a read.
  defp found(scope, application, template, given)
       when is_binary(application) and is_binary(template) do
    case {Applications.get_application_by_name(application), template_named(template)} do
      {%Application{} = app, %Template{} = template} -> {:ok, app, template}
      _none -> unknown(scope, :platform, given, @read, :service)
    end
  end

  defp found(scope, _application, _template, given),
    do: unknown(scope, :platform, given, @read, :service)

  # The application, the template and the service, for a change by `side`.
  defp found(scope, {application, template, service}, given, action, side)
       when is_binary(application) and is_binary(template) and is_binary(service) do
    app = Applications.get_application_by_name(application)
    found_service = Applications.get_application_by_name(service)

    case {app, template_named(template), found_service} do
      {%Application{} = app, %Template{} = template, %Application{} = service} ->
        {:ok, app, template, service}

      {%Application{} = app, nil, %Application{} = service} ->
        unknown(scope, side_scope(side, app, service), given, action, side)

      _none ->
        unknown(scope, :platform, given, action, side)
    end
  end

  defp found(scope, _names, given, action, side),
    do: unknown(scope, :platform, given, action, side)

  defp side_scope(:service, _app, service), do: {:application, service.id}
  defp side_scope(:application, app, _service), do: {:application, app.id}

  # D-82's way: an application, a service or a template that is none is told only to someone who
  # holds the side's capability at the whole platform, where every application is, as #1689 keeps
  # a name's existence from anyone else. A template alone that is none is told to whoever holds it
  # over the application or the service, as for role entries.
  defp unknown(scope, at, given, action, side) do
    capability = capability(side)

    if Authority.allowed?(principal(scope), capability, at) do
      {:error, :not_found}
    else
      refused(scope, action, capability: capability, details: given)
    end
  end

  defp capability(:service), do: @deploy
  defp capability(:application), do: @approve

  defp details(app, template, service, source),
    do: %{
      "application" => app.name,
      "template" => template.name,
      "template_id" => template.id,
      "service" => service.name,
      "source" => source.name
    }
end
