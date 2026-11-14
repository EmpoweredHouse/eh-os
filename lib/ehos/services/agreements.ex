defmodule Ehos.Services.Agreements do
  @moduledoc """
  Records service agreements (D-175): that one application, in one environment, may call one
  utility service there.

  An application asks by `needs.services` in its `ehos.yaml/v8`, which its deployment's spec
  carries as `services`, the services' names. Asking is not calling: the operator admits the
  application's pods to the service's, and gives them the service's address, only while a service
  agreement holds (`holding/0`), which the governance plane writes into both deployments' objects.

  - `requests/3` lists, for the environment tab of a utility service or of an application, each
    service agreement asked for or given there in which it is either side;
  - `agree/4` gives one, for someone who holds `ehos.application.deploy` for the service there, and
    only to an application whose deployment in force there asks for the service;
  - `withdraw/4` withdraws one, for the same people, and keeps its row marked withdrawn;
  - `holding/0` lists every service agreement that holds, with the address of the service, for
    the deployments' writer and their poller.

  A service agreement is keyed by the service's, the application's and the environment's ids, so
  an environment created again under a removed one's name inherits none. Each one given and each
  one withdrawn is a decision in the audit record, allowed or refused.
  """

  import Ecto.Query, only: [from: 2]

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Principals
  alias Ehos.Repo
  alias Ehos.Services.Agreement
  alias Ehos.Workloads

  @deploy "ehos.application.deploy"
  @max_callers Ehos.Cluster.max_callers()
  @register "ehos.application.register"

  # `Ehos.Deployments` is a context above this one: its table is named here, not its schema. The
  # states in force, as `Ehos.Deployments.Deployment.in_force/0` names them, are literal in the
  # queries for the partial indexes on them.
  @in_force ["pending", "activating", "active"]

  @typedoc """
  A service agreement asked for or given in an environment: the utility service and the
  application, by name and id; whether a deployment of the application in force there asks for the
  service (`asks`); whether the service has a deployment in force there (`deployed`); the
  agreement, if one is given, with who gave it; and whether it holds now, so the network admits the
  application (`holds`).
  """
  @type request :: %{
          service: String.t(),
          service_id: Ecto.UUID.t() | nil,
          application: String.t(),
          application_id: Ecto.UUID.t(),
          environment: Environment.t(),
          asks: boolean(),
          deployed: boolean(),
          agreement: Agreement.t() | nil,
          by: String.t() | nil,
          holds: boolean()
        }

  @typedoc """
  A service agreement that holds: the service and the application, by id and name, the
  environment's id, and the entry and port of the service's address there, from its newest
  deployment in force, or nil when it has none or serves nothing.
  """
  @type holding :: %{
          service_id: Ecto.UUID.t(),
          service: String.t(),
          application_id: Ecto.UUID.t(),
          application: String.t(),
          environment_id: Ecto.UUID.t(),
          address: %{entry: String.t(), port: pos_integer()} | nil
        }

  @doc """
  What `application`'s tab of `environment` shows of service agreements, for someone who holds
  `ehos.application.deploy` or `ehos.application.register` for it there, as the tab's deployments
  are: for a utility service, the applications that ask for it there or are agreed to; for an
  application, the services it asks for there or is agreed for. In the order of the other side's
  name.
  """
  @spec requests(Scope.t() | nil, Application.t(), Environment.t()) ::
          {:ok, [request()]} | {:error, :forbidden}
  def requests(scope, %Application{} = application, %Environment{} = environment) do
    at = {:application, application.id, environment.id}
    person = scope && scope.person

    if Authority.allowed?(person, @deploy, at) or Authority.allowed?(person, @register, at),
      do: {:ok, read_requests(application, environment)},
      else: {:error, :forbidden}
  end

  defp read_requests(application, environment) do
    asked = asked(environment_id: environment.id)
    deployed = deployed(environment_id: environment.id)
    agreements = Repo.all(agreements_query(application, environment))
    labels = agreements |> Enum.map(fn {g, _s, _a} -> g.agreed_by_id end) |> Principals.labels()

    agreed =
      Map.new(agreements, fn {g, service, caller} ->
        {{service.name, caller.id}, {g, service, caller}}
      end)

    pairs =
      agreed
      |> Map.new(fn {key, {_g, service, caller}} -> {key, {service.id, caller}} end)
      |> Map.merge(asking(application, environment, asked))

    pairs
    |> Enum.map(fn {{service_name, caller_id} = key, {service_id, caller}} ->
      agreement = with {g, _s, _a} <- Map.get(agreed, key), do: g
      asks = MapSet.member?(asked, {caller_id, environment.id, service_name})

      %{
        service: service_name,
        service_id: service_id,
        application: caller.name,
        application_id: caller.id,
        environment: environment,
        asks: asks,
        deployed: is_binary(service_id) and Map.has_key?(deployed, {service_id, environment.id}),
        agreement: agreement,
        by: agreement && label(labels, agreement.agreed_by_id),
        holds: agreement != nil and asks
      }
    end)
    |> Enum.sort_by(&if(application.kind == :service, do: &1.application, else: &1.service))
  end

  # A utility service is asked for by the applications whose deployment in force there names it;
  # an application asks for the services its own names, registered as one or not.
  defp asking(%Application{kind: :service} = service, environment, asked) do
    callers =
      for {caller_id, environment_id, name} <- asked,
          environment_id == environment.id and name == service.name,
          do: caller_id

    Map.new(
      Repo.all(from a in Application, where: a.id in ^callers),
      &{{service.name, &1.id}, {service.id, &1}}
    )
  end

  defp asking(%Application{} = caller, environment, asked) do
    names =
      for {caller_id, environment_id, name} <- asked,
          caller_id == caller.id and environment_id == environment.id,
          do: name

    services =
      Map.new(
        Repo.all(from a in Application, where: a.name in ^names and a.kind == :service),
        &{&1.name, &1.id}
      )

    Map.new(names, &{{&1, caller.id}, {Map.get(services, &1), caller}})
  end

  defp agreements_query(application, environment) do
    query =
      from g in Agreement,
        join: s in assoc(g, :service),
        join: a in assoc(g, :application),
        where: g.environment_id == ^environment.id and is_nil(g.withdrawn_at),
        select: {g, s, a}

    if application.kind == :service,
      do: from([g] in query, where: g.service_id == ^application.id),
      else: from([g] in query, where: g.application_id == ^application.id)
  end

  defp label(labels, id) do
    case Map.fetch(labels, id) do
      {:ok, %{label: label}} -> label
      :error -> nil
    end
  end

  # Each service a deployment in force asks for, as `{application_id, environment_id, name}`, in
  # environments not removed.
  defp asked(where) do
    from(d in "deployments",
      join: e in Environment,
      on: e.id == d.environment_id,
      where:
        d.state in @in_force and is_nil(e.removed_at) and
          fragment("jsonb_typeof(?->'services') = 'array'", d.spec),
      select:
        {type(d.application_id, :binary_id), type(d.environment_id, :binary_id),
         fragment("?->'services'", d.spec)}
    )
    |> filtered(where)
    |> Repo.all()
    |> Enum.flat_map(fn {application_id, environment_id, names} ->
      for name <- names, is_binary(name), do: {application_id, environment_id, name}
    end)
    |> MapSet.new()
  end

  # The deployment in force of each utility service in each environment not removed, as the entry
  # and port of its first entry, or nil when it serves none: the active one, whose pods serve now,
  # or else the newest. A deployment on its way moves no caller's address before it is active, and
  # one that fails moves none at all.
  defp deployed(where) do
    from(d in "deployments",
      join: a in Application,
      on: a.id == d.application_id,
      join: e in Environment,
      on: e.id == d.environment_id,
      where: d.state in @in_force and is_nil(e.removed_at) and a.kind == :service,
      order_by: [desc: fragment("? = 'active'", d.state), desc: d.inserted_at],
      select:
        {type(d.application_id, :binary_id), type(d.environment_id, :binary_id),
         fragment("?->'serves'->0", d.spec)}
    )
    |> filtered(where)
    |> Repo.all()
    |> Enum.reduce(%{}, fn {service_id, environment_id, serve}, newest ->
      Map.put_new(newest, {service_id, environment_id}, address(serve))
    end)
  end

  defp filtered(query, []), do: query

  defp filtered(query, environment_id: id),
    do: from([d] in query, where: d.environment_id == type(^id, :binary_id))

  defp filtered(query, environment_ids: ids),
    do: from([d] in query, where: d.environment_id in type(^ids, {:array, :binary_id}))

  defp address(%{"name" => entry, "port" => port}) when is_binary(entry) and is_integer(port),
    do: %{entry: entry, port: port}

  defp address(_serve), do: nil

  @doc """
  Every service agreement that holds (D-175): given and not withdrawn, in an environment not
  removed, while a deployment of the application in force there asks for the service. Each with the
  address of the service there, from its newest deployment in force, or nil when it has none or
  serves nothing: such a service agreement still admits the application, and gives it no address.
  The governance plane writes them into the objects of both sides' deployments.
  """
  @spec holding() :: [holding()]
  def holding do
    given =
      Repo.all(
        from g in Agreement,
          join: s in assoc(g, :service),
          join: a in assoc(g, :application),
          join: e in assoc(g, :environment),
          where: is_nil(g.withdrawn_at) and is_nil(e.removed_at),
          select: {g, s.name, a.name}
      )

    holding(given)
  end

  # The poller asks each pass: where no service agreement is given, nothing else is read, and the
  # deployments read are those of the environments where one is.
  defp holding([]), do: []

  defp holding(given) do
    where = [
      environment_ids: given |> Enum.map(fn {g, _s, _a} -> g.environment_id end) |> Enum.uniq()
    ]

    asked = asked(where)
    deployed = deployed(where)

    given
    |> Enum.filter(fn {g, service, _caller} ->
      MapSet.member?(asked, {g.application_id, g.environment_id, service})
    end)
    |> Enum.map(fn {g, service, caller} ->
      %{
        service_id: g.service_id,
        service: service,
        application_id: g.application_id,
        application: caller,
        environment_id: g.environment_id,
        address: Map.get(deployed, {g.service_id, g.environment_id})
      }
    end)
  end

  @typedoc "Why a service agreement or its withdrawal was refused; each is recorded."
  @type refusal :: :forbidden | :not_found | :not_requested | :too_many_callers

  @doc """
  Agrees, as a decision of `scope`, that the application `application_id` may call the utility
  service `service_id` in the environment `environment_id` (D-175).

  Refused, and recorded: `:forbidden` without `ehos.application.deploy` for the service there;
  `:not_found` when the service is not a utility service, the application is not an application,
  the environment was removed, or it is an ephemeral environment, which belongs to one application
  (D-98); `:not_requested` unless a deployment of the application in force there asks for the
  service; `:too_many_callers` when as many service agreements as a utility service's object can
  name, `Ehos.Cluster.max_callers/0`, are given for it there already. A service agreement already
  given is given again without a change, and recorded.
  """
  @spec agree(Scope.t() | nil, String.t(), String.t(), String.t()) ::
          {:ok, Agreement.t()} | {:error, refusal()}
  def agree(scope, service_id, application_id, environment_id) do
    decide(scope, "service.agree", {service_id, application_id, environment_id}, fn
      service, caller, environment ->
        cond do
          not requested?(service, caller, environment) -> {:error, :not_requested}
          full?(service, caller, environment) -> {:error, :too_many_callers}
          true -> {:ok, insert(scope, service, caller, environment)}
        end
    end)
  end

  @doc """
  Withdraws, as a decision of `scope`, the service agreement that the application may call the
  utility service in the environment (D-175). Refused, and recorded, as `agree/4` is, and as
  `:not_found` when none is given. The application opens no new connection to the service once the
  operator writes the service's rule again.
  """
  @spec withdraw(Scope.t() | nil, String.t(), String.t(), String.t()) ::
          {:ok, Agreement.t()} | {:error, refusal()}
  def withdraw(scope, service_id, application_id, environment_id) do
    decide(scope, "service.withdraw", {service_id, application_id, environment_id}, fn
      service, caller, environment ->
        case agreement(service.id, caller.id, environment.id) do
          nil -> {:error, :not_found}
          agreement -> {:ok, withdrawn(agreement)}
        end
    end)
  end

  # Marked, not deleted. Two withdrawals take the application's row one after the other, so the
  # second reads it withdrawn already, and is refused as one with no service agreement.
  defp withdrawn(agreement),
    do: Repo.update!(Ecto.Changeset.change(agreement, withdrawn_at: DateTime.utc_now()))

  # The decision, under the environment's shared lock, which its removal waits for (D-58), and the
  # service's and the application's rows, which a deployment of each takes, in the order a
  # deployment takes them: a service agreement is decided against what is in force, and not in the
  # middle of a deployment of either. The service's row first: no decision takes an application's
  # row and then a service's, so two decisions never wait for each other.
  defp decide(scope, action, given, decided) do
    ids = ids(given)
    at = at(given)

    entry = [
      capability: @deploy,
      scope: at,
      details: details(given)
    ]

    Audit.decide(scope, action, entry, fn ->
      with :ok <- allowed(scope, at),
           {service_id, application_id, environment_id} <- ids || :not_found,
           %Environment{} = environment <-
             Environments.lock_current(environment_id, :share) || :not_found,
           %Application{kind: :service} = service <-
             Applications.lock_application(service_id) || :not_found,
           %Application{kind: :application} = caller <-
             Applications.lock_application(application_id) || :not_found,
           # D-98: an ephemeral environment belongs to one application, so it never holds both.
           true <- Environments.of_application?(environment, service.id) || :not_found,
           true <- Environments.of_application?(environment, caller.id) || :not_found,
           {:ok, value} <- decided.(service, caller, environment) do
        # An allowed decision names the service's workload there as its subject, so its record
        # shows each service agreement given and withdrawn.
        workload = Workloads.get(service.id, environment.id)

        {:ok, value,
         subject_id: workload && workload.id,
         details: %{
           "service" => service.name,
           "application" => caller.name,
           "environment" => environment.name
         }}
      else
        :not_found -> {:error, :not_found}
        %Application{} -> {:error, :not_found}
        {:error, _reason} = refused -> refused
      end
    end)
  end

  # An event can carry any bytes: only ids in their text form are looked up, and anything else
  # names nothing. Ecto.UUID.cast/1 alone would also take sixteen raw bytes as an id.
  defp ids({service_id, application_id, environment_id}) do
    if id?(service_id) and id?(application_id) and id?(environment_id),
      do:
        {String.downcase(service_id), String.downcase(application_id),
         String.downcase(environment_id)}
  end

  defp id?(id), do: is_binary(id) and byte_size(id) == 36 and Ecto.UUID.cast(id) != :error

  # Where the decision is authorized: the service in the environment, as far as their ids name
  # them, so that a person who may deploy the service there hears that a caller who is none is not
  # found. A caller's id takes no part: whoever may deploy the service there decides for any.
  defp at({service_id, _application_id, environment_id}) do
    cond do
      id?(service_id) and id?(environment_id) ->
        {:application, String.downcase(service_id), String.downcase(environment_id)}

      id?(service_id) ->
        {:application, String.downcase(service_id)}

      true ->
        :platform
    end
  end

  defp details({service_id, application_id, environment_id}),
    do: %{
      "service_id" => Audit.given(service_id),
      "application_id" => Audit.given(application_id),
      "environment_id" => Audit.given(environment_id)
    }

  defp allowed(scope, at) do
    if Authority.allowed?(scope && scope.person, @deploy, at),
      do: :ok,
      else: {:error, :forbidden}
  end

  defp requested?(service, caller, environment) do
    Repo.exists?(
      from d in "deployments",
        where:
          d.application_id == type(^caller.id, :binary_id) and
            d.environment_id == type(^environment.id, :binary_id) and d.state in @in_force and
            fragment("jsonb_typeof(?->'services') = 'array'", d.spec) and
            fragment("jsonb_exists(?->'services', ?)", d.spec, ^service.name)
    )
  end

  # The callers a service's object names are bounded, so are the service agreements given for it
  # there: decided under the service's row, which every agreement for it takes.
  defp full?(service, caller, environment) do
    Repo.aggregate(
      from(g in Agreement,
        where:
          g.service_id == ^service.id and g.environment_id == ^environment.id and
            g.application_id != ^caller.id and is_nil(g.withdrawn_at)
      ),
      :count
    ) >= @max_callers
  end

  # One given is kept as it is; one withdrawn is given again by this person. `insert_all`, where
  # the conflict's `where` decides: an insert that touches no row is no error.
  defp insert(scope, service, caller, environment) do
    now = DateTime.utc_now()

    {_count, _} =
      Repo.insert_all(
        Agreement,
        [
          %{
            id: Ecto.UUID.generate(),
            service_id: service.id,
            application_id: caller.id,
            environment_id: environment.id,
            agreed_by_id: scope.person.id,
            inserted_at: now
          }
        ],
        on_conflict:
          from(g in Agreement,
            where: not is_nil(g.withdrawn_at),
            update: [set: [withdrawn_at: nil, agreed_by_id: ^scope.person.id, inserted_at: ^now]]
          ),
        conflict_target: [:service_id, :application_id, :environment_id]
      )

    agreement(service.id, caller.id, environment.id)
  end

  defp agreement(service_id, application_id, environment_id),
    do:
      Repo.one(
        from g in Agreement,
          where:
            g.service_id == ^service_id and g.application_id == ^application_id and
              g.environment_id == ^environment_id and is_nil(g.withdrawn_at)
      )
end
