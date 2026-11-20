defmodule Ehos.TemplateEntries.ServiceEntries do
  @moduledoc """
  The service entries of an environment template (D-188, rules 1 and 2): for one application, a
  utility service it may call, and a production environment, the source, whose version in force of
  the service its ephemeral environments made from the template are to get a copy of. The
  application's deployment there makes the copy (`Ehos.Deployments`), and checks each setter's
  authority again then.

  - **The service's side** sets and removes an entry: a person who holds `ehos.application.deploy`
    over the service, at its scope or the whole platform. `ehos.environment.manage` is not enough.
  - **The application's side**: a person who holds `ehos.release.approve` over the application, at
    its scope or the whole platform. Where the service's version in force in the source names hosts
    outside the installation, it agrees to the hosts it was shown, which the entry keeps; the
    agreement covers builds no person reviewed, since a pipeline makes most previews. It removes an
    entry too, so that an entry whose copy cannot be made never holds its previews up (D-190).

  Each change is a decision, recorded allowed, or refused up to D-169's bound, with the setter on
  the entry. Each function takes the names EHOS's API takes. A name that names nothing is told apart
  from a refusal only to someone who holds the capability where it would be.
  """

  import Ecto.Query, warn: false
  import Ehos.TemplateEntries.Decision

  alias Ehos.Accounts.{Person, Scope}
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
  @remove "environment_template.remove_service_entry"

  @typedoc "Why a change or a read was refused; recorded up to D-169's bound."
  @type refusal ::
          :forbidden
          | :not_found
          | :not_a_person
          | :not_a_service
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

    with {:ok, app} <- named(scope, application, :read, given, @read),
         {:ok, template} <- read_template(scope, app, template, given) do
      readable(scope, app, entries(app, template), given)
    end
  end

  @typedoc "A service entry as `listed/0` says it, with its environment template and application."
  @type placed :: %{template: Template.t(), application: String.t(), listed: listed()}

  @doc """
  Whether `scope` reads service entries on the page of `application`, without reading them: for a
  utility service, a person who may deploy it, who sets and removes the entries that name it; for
  any other application, a reader of every entry it holds (`list/3`).
  """
  @spec readable?(Scope.t() | nil, Application.t()) :: boolean()
  def readable?(scope, %Application{kind: :service, id: id}), do: deploys?(principal(scope), id)
  def readable?(scope, %Application{} = app), do: application_reader?(principal(scope), app)

  @doc """
  For the console, what each environment template holds for `application`, keyed by the template's
  id, for a reader of every entry (`list/3`); nil for anyone else. It records nothing: the page
  asks it each time it shows the tab.
  """
  @spec on_application(Scope.t() | nil, Application.t()) ::
          %{Ecto.UUID.t() => [listed()]} | nil
  def on_application(scope, %Application{} = app) do
    if application_reader?(principal(scope), app) do
      Repo.all(
        from e in TemplateServiceEntry,
          join: s in assoc(e, :service),
          where: e.application_id == ^app.id,
          order_by: s.name,
          preload: [service: s, source: []]
      )
      |> Enum.group_by(& &1.template_id)
      |> Map.new(fn {template_id, entries} -> {template_id, listed(entries)} end)
    end
  end

  @doc """
  For the console, the service entries that name the utility service `service`, for a person who
  may deploy it, which may set and remove them, in the order of the template's and the
  application's names; nil for anyone else. It records nothing.
  """
  @spec of_service(Scope.t() | nil, Application.t()) :: [placed()] | nil
  def of_service(scope, %Application{kind: :service} = service) do
    if deploys?(principal(scope), service.id),
      do: placed(from(e in TemplateServiceEntry, where: e.service_id == ^service.id))
  end

  def of_service(_scope, %Application{}), do: nil

  @doc """
  For the console, the service entries whose service names hosts outside the installation, for
  the applications whose releases the person `scope` may approve at their scope or the whole
  platform, which agree to those hosts, withdraw that agreement and remove the entries (D-188,
  D-190), in the order of the template's and the application's names. None for anyone else, an
  agent included. It records nothing.
  """
  @spec for_approver(Scope.t() | nil) :: [placed()]
  def for_approver(%Scope{person: %Person{} = person}) do
    from(e in TemplateServiceEntry)
    |> placed()
    |> Enum.filter(&(&1.listed.hosts != []))
    |> then(fn placed ->
      approved =
        placed
        |> Enum.map(& &1.listed.entry.application_id)
        |> Enum.uniq()
        |> Enum.filter(&Authority.allowed?(person, @approve, {:application, &1}))
        |> MapSet.new()

      Enum.filter(placed, &MapSet.member?(approved, &1.listed.entry.application_id))
    end)
  end

  def for_approver(_scope), do: []

  defp placed(query) do
    entries =
      Repo.all(
        from e in query,
          join: t in assoc(e, :template),
          join: a in assoc(e, :application),
          join: s in assoc(e, :service),
          order_by: [t.name, a.name, s.name],
          preload: [template: t, application: a, service: s, source: []]
      )

    for {entry, listed} <- Enum.zip(entries, listed(entries)),
        do: %{template: entry.template, application: entry.application.name, listed: listed}
  end

  @doc """
  Sets the service entry on `template` for `application` and the utility service `service`, with
  the production environment `source`, as a decision of `scope`, who needs
  `ehos.application.deploy` over the service. An entry already there takes the new source and
  setter; where the source changes, its application's side is cleared, since the hosts it agreed
  to were another environment's. Set again with the same source, it keeps the application's side,
  which still holds only for the hosts it agreed to.

  Refused, and recorded up to D-169's bound: `:not_a_service` when `service` is not a utility
  service; `:not_found` when `application` names no application that may call one, or `template`
  no template; `:not_production` when `source` is not a production environment, or is none.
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

    with {:ok, service} <- named(scope, service, :service, given, action),
         entry = [capability: @deploy, scope: {:application, service.id}, details: given],
         :ok <- may_decide(scope, @deploy, {:application, service.id}, action, entry) do
      decide(scope, action, entry, fn ->
        set_decided(scope, {application, template, source}, service)
      end)
    end
  end

  defp set_decided(scope, {application, template, source}, service) do
    with {:ok, setter} <- allowed(scope, @deploy, {:application, service.id}),
         :ok <- utility_service(service),
         # The source first: it names no application, so its refusal reads the same whatever the
         # other names are (#1689).
         {:ok, source} <- production(source),
         {:ok, app} <- caller(application),
         {:ok, locked} <- locked_template(template) do
      entry = entry_set(locked, app, service, source, setter)
      [listed] = listed([%{entry | service: service, source: source}])

      {:ok, listed,
       details: Map.merge(details(app, locked, service, source), %{"hosts" => listed.hosts})}
    end
  end

  @doc """
  Removes the service entry on `template` for `application` and `service`, as a decision of
  `scope`, for either side (D-190): who holds `ehos.release.approve` over the application is
  decided as the application's side, and anyone else as the service's side, who needs
  `ehos.application.deploy` over the service. The record names the side. A copy already in an
  ephemeral environment stays until the application's next deployment there (D-188, rule 6).

  Refused, and recorded up to D-169's bound, as `:not_found` when the template holds no such entry,
  which is also the answer for a template that is none, and for each side for the name of the other
  side's party that is none. A holder of `ehos.release.approve` at the whole platform is told an
  application that is none as `:not_found`, unrecorded, as `agree/5` tells it.
  """
  @spec remove(Scope.t() | nil, String.t(), String.t(), String.t()) ::
          {:ok, TemplateServiceEntry.t()} | {:error, refusal()}
  def remove(scope, application, template, service) do
    given =
      given(%{"application" => application, "template" => template, "service" => service})

    case removing_side(scope, application) do
      {:application, app} -> remove_as_application(scope, app, {template, service}, given)
      :not_found -> {:error, :not_found}
      :service -> remove_as_service(scope, {application, template, service}, given)
    end
  end

  @doc """
  The service entries of the template `template_id` for the application `application_id`, each
  with its service and its source, in the order of the services' ids, for the deployment that
  copies them (D-188, rule 3). The template's row is held shared until the deployment's
  transaction ends, so no entry is set, agreed to, withdrawn or removed while it decides. It reads
  without a scope and decides nothing: the deployment checks each entry's setters itself.
  """
  @spec for_copies(Ecto.UUID.t(), Ecto.UUID.t()) :: [TemplateServiceEntry.t()]
  def for_copies(template_id, application_id) do
    _held = Repo.one(from t in Template, where: t.id == ^template_id, lock: "FOR SHARE")

    Repo.all(
      from e in TemplateServiceEntry,
        where: e.template_id == ^template_id and e.application_id == ^application_id,
        order_by: e.service_id,
        preload: [:service, :source]
    )
  end

  # D-190: the application's side is asked first, with nothing recorded, so that a caller who acts
  # for the application reads no other name before its capability over it is found. Anyone else is
  # the service's side, decided as before D-190, whatever the application's name is; a holder of
  # the application's side at the whole platform is told an application that is none, as `agree/5`
  # tells it (#1689).
  defp removing_side(scope, application) do
    found = is_binary(application) and Applications.get_application_by_name(application)
    side_of(principal(scope), found)
  end

  defp side_of(person, %Application{} = app) do
    if Authority.allowed?(person, @approve, {:application, app.id}),
      do: {:application, app},
      else: :service
  end

  defp side_of(person, _none),
    do: if(Authority.allowed?(person, @approve, :platform), do: :not_found, else: :service)

  defp remove_as_application(scope, app, {template, service}, given) do
    entry = [capability: @approve, scope: {:application, app.id}, details: given]

    with :ok <- may_decide(scope, @approve, {:application, app.id}, @remove, entry) do
      decide(scope, @remove, entry, fn ->
        removed_by_application(scope, app, {template, service})
      end)
    end
  end

  defp removed_by_application(scope, app, {template, service}) do
    with {:ok, _person} <- allowed(scope, @approve, {:application, app.id}),
         {:ok, locked} <- locked_template(template),
         {:ok, entry} <- held(locked, app, service) do
      removed(entry, app, locked, "application")
    end
  end

  defp remove_as_service(scope, {application, template, service}, given) do
    with {:ok, service} <- named(scope, service, :service, given, @remove),
         entry = [capability: @deploy, scope: {:application, service.id}, details: given],
         :ok <- may_decide(scope, @deploy, {:application, service.id}, @remove, entry) do
      decide(scope, @remove, entry, fn ->
        removed_by_service(scope, {application, template}, service)
      end)
    end
  end

  defp removed_by_service(scope, {application, template}, service) do
    with {:ok, _setter} <- allowed(scope, @deploy, {:application, service.id}),
         {:ok, app} <- caller(application),
         {:ok, locked} <- locked_template(template),
         {:ok, entry} <- held(locked, app, service) do
      removed(entry, app, locked, "service")
    end
  end

  defp removed(entry, app, template, side) do
    details = Map.put(details(app, template, entry.service, entry.source), "side", side)
    {:ok, Repo.delete!(entry), details: details}
  end

  @doc """
  Gives the application's side of the service entry on `template` for `application` and
  `service`, as a decision of `scope`, who needs `ehos.release.approve` over the application:
  that what the application's previews send the copy may reach `shown`, the hosts the person was
  shown, each `host:port`, which are those the service's version in force in the source names. The
  entry and the audit record keep them.

  Refused, and recorded up to D-169's bound: `:not_found` when the template holds no such entry,
  which is also the answer for a service or a template that is none; `:no_hosts` when the
  service's version in force in the source names no host, so the service's side alone is enough;
  `:hosts_changed` when `shown` are not those hosts.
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

    with {:ok, app} <- named(scope, application, :application, given, action),
         entry = [capability: @approve, scope: {:application, app.id}, details: given],
         :ok <- may_decide(scope, @approve, {:application, app.id}, action, entry) do
      decide(scope, action, entry, fn ->
        agree_decided(scope, app, {template, service}, shown)
      end)
    end
  end

  defp agree_decided(scope, app, {template, service}, shown) do
    with {:ok, person} <- allowed(scope, @approve, {:application, app.id}),
         {:ok, locked} <- locked_template(template),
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

      [listed] = listed([agreed])

      # The hosts agreed to, as compared, not a second read of those in force.
      {:ok, listed,
       details:
         Map.merge(details(app, locked, agreed.service, agreed.source), %{
           "hosts" => agreed.application_hosts
         })}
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

    with {:ok, app} <- named(scope, application, :application, given, action),
         entry = [capability: @approve, scope: {:application, app.id}, details: given],
         :ok <- may_decide(scope, @approve, {:application, app.id}, action, entry) do
      decide(scope, action, entry, fn ->
        withdraw_decided(scope, app, {template, service})
      end)
    end
  end

  defp withdraw_decided(scope, app, {template, service}) do
    with {:ok, _person} <- allowed(scope, @approve, {:application, app.id}),
         {:ok, locked} <- locked_template(template),
         {:ok, entry} <- held(locked, app, service),
         :ok <- side_given(entry) do
      withdrawn =
        entry
        |> Ecto.Changeset.change(
          application_agreed_by_id: nil,
          application_agreed_at: nil,
          application_hosts: []
        )
        |> Repo.update!()

      [listed] = listed([withdrawn])
      {:ok, listed, details: details(app, locked, withdrawn.service, withdrawn.source)}
    end
  end

  defp side_given(%TemplateServiceEntry{application_agreed_at: %DateTime{}}), do: :ok
  defp side_given(_entry), do: {:error, :not_found}

  # D-188, rule 1: a utility service, called by an application that is not one.
  defp utility_service(%Application{kind: :service}), do: :ok
  defp utility_service(_application), do: {:error, :not_a_service}

  # #1689: an application that is none, or a utility service, which calls none, is told as no
  # entry is, so the service's side learns no more of a name than a change it may make tells it.
  defp caller(name) when is_binary(name) do
    case Applications.get_application_by_name(name) do
      %Application{kind: :application} = app -> {:ok, app}
      _none -> {:error, :not_found}
    end
  end

  defp caller(_name), do: {:error, :not_found}

  defp locked_template(name) when is_binary(name) do
    case template_named(name) do
      %Template{} = template -> lock_template(template)
      nil -> {:error, :not_found}
    end
  end

  defp locked_template(_name), do: {:error, :not_found}

  # A production environment, held shared until the decision commits, as other decisions that
  # name an environment hold it: a removal that committed first is seen. A removal that waits goes
  # on after the entry, which then names a source with no version in force, which a copy skips.
  # Only a production row is locked, so a name of another kind answers at once, as one that is none.
  defp production(name) when is_binary(name) do
    with %Environment{type: :production, id: id} <- Environments.get_environment_by_name(name),
         %Environment{type: :production} = source <- Environments.lock_current(id) do
      {:ok, source}
    else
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
          set_by_id: setter.id,
          set_at: DateTime.utc_now()
        })

      %TemplateServiceEntry{source_id: same} = entry when same == source.id ->
        Repo.update!(
          Ecto.Changeset.change(entry, set_by_id: setter.id, set_at: DateTime.utc_now())
        )

      entry ->
        entry
        |> Ecto.Changeset.change(
          source_id: source.id,
          set_by_id: setter.id,
          set_at: DateTime.utc_now(),
          application_agreed_by_id: nil,
          application_agreed_at: nil,
          application_hosts: []
        )
        |> Repo.update!()
    end
  end

  # The entry, with its service and source; a service named by a name that is none holds none.
  defp held(template, app, %Application{id: service_id}),
    do: held_query(template, app, dynamic([e], e.service_id == ^service_id))

  defp held(template, app, service) when is_binary(service) do
    held_query(
      template,
      app,
      dynamic([e, service: s], s.name == ^service and s.kind == :service)
    )
  end

  defp held(_template, _app, _service), do: {:error, :not_found}

  defp held_query(template, app, service) do
    entry =
      Repo.one(
        from e in TemplateServiceEntry,
          join: s in assoc(e, :service),
          as: :service,
          where: e.template_id == ^template.id and e.application_id == ^app.id,
          where: ^service,
          preload: [service: s, source: []]
      )

    if entry, do: {:ok, entry}, else: {:error, :not_found}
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

    if application_reader?(person, app),
      do: {:ok, listed(entries)},
      else: theirs(scope, app, Enum.filter(entries, &deploys?(person, &1.service_id)), given)
  end

  defp theirs(scope, app, [], given),
    do: refused(scope, @read, capability: @deploy, scope: {:application, app.id}, details: given)

  defp theirs(_scope, _app, entries, _given), do: {:ok, listed(entries)}

  # A template that is none is told to whoever reads every entry the application holds, as for its
  # role entries; anyone else is refused as where it holds none of theirs.
  defp read_template(scope, app, name, given) do
    case template_named(name) do
      %Template{} = template ->
        {:ok, template}

      nil ->
        if application_reader?(principal(scope), app),
          do: {:error, :not_found},
          else: theirs(scope, app, [], given)
    end
  end

  defp application_reader?(person, app),
    do:
      Authority.allowed?(person, @deploy, {:application, app.id}) or
        Authority.allowed?(person, @approve, {:application, app.id})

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

  # Agreed while every host in force is one it agreed to: a host the source's version drops keeps it
  # agreed, and one it adds makes it wait, so nobody agrees to a host they were not shown.
  defp application_side(_entry, []), do: :not_needed

  defp application_side(%TemplateServiceEntry{application_agreed_at: %DateTime{}} = entry, hosts),
    do: if(Enum.all?(hosts, &(&1 in entry.application_hosts)), do: :agreed, else: :waiting)

  defp application_side(_entry, _hosts), do: :waiting

  # The party the caller acts for, looked up first, so the capability over it decides before any
  # other name is read. D-82's way: a name that is none is told only to someone who holds the
  # side's capability at the whole platform, where every application is (#1689).
  defp named(scope, name, side, given, action) do
    case is_binary(name) and Applications.get_application_by_name(name) do
      %Application{} = app -> {:ok, app}
      _none -> unknown(scope, side, given, action)
    end
  end

  defp unknown(scope, side, given, action) do
    person = principal(scope)

    if Enum.any?(capabilities(side), &Authority.allowed?(person, &1, :platform)) do
      {:error, :not_found}
    else
      refused(scope, action, capability: hd(capabilities(side)), details: given)
    end
  end

  # A read is told a name that is none by either capability that reads every entry.
  defp capabilities(:service), do: [@deploy]
  defp capabilities(:application), do: [@approve]
  defp capabilities(:read), do: [@deploy, @approve]

  defp details(app, template, service, source),
    do: %{
      "application" => app.name,
      "template" => template.name,
      "template_id" => template.id,
      "service" => service.name,
      "source" => source.name
    }
end
