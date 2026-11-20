defmodule Ehos.Services.Agreements do
  @moduledoc """
  Records service agreements (D-175): that one application, in one environment, may call one
  utility service there.

  An application asks by `needs.services` in its `ehos.yaml/v8`, which its deployment's spec
  carries as `services`, the services' names. Asking is not calling: the operator admits the
  application's pods to the service's, and gives them the service's address, only while a service
  agreement holds (`holding/0`), which the governance plane writes into both deployments' objects.

  - `requests/3` lists, for the environment tab of a utility service or of an application, each
    service agreement asked for or given there in which it is either side, with the hosts outside
    the installation that the service's version in force there names;
  - `agree/4` gives one, for someone who holds `ehos.application.deploy` for the service there, and
    only to an application whose deployment in force there asks for the service;
  - `withdraw/4` withdraws one, for the same people, and keeps its row marked withdrawn;
  - `agree_for_application/5` and `withdraw_for_application/4` give and withdraw the application's
    side, for someone who holds `ehos.release.approve` for the application there, where the
    service names a host outside;
  - `requests_of/2` lists the callers of a utility service as `requests/3` does, with no check of
    who reads them, for the review of its promotion alone, which names each caller only to someone
    who may see it;
  - `for_approver/1` lists the service agreements whose application's side a person may give or
    withdraw;
  - `holding/0` lists every service agreement that holds, with the address of the service, for
    the deployments' writer and their poller.

  Where the service's version in force there names a host, a service agreement holds only once
  the application's side has agreed too: what the application sends the service can reach those
  hosts, which the application's own authority does not name. The two sides may be one person.
  A promotion of the service that adds a host agrees for the application's side of each caller
  (`callers/2`, `agreed_by_promotion/4`).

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
  alias Ehos.Environments.{Environment, Templates}
  alias Ehos.Principals
  alias Ehos.Repo
  alias Ehos.Services.Agreement
  alias Ehos.Workloads

  @approve "ehos.release.approve"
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
  agreement, if one is given, with who gave it; the hosts outside the installation that the
  service's version in force there names, each `host:port` (`hosts`); the application's side:
  `:not_needed` where the service names no host, else `:waiting` or `:agreed`, with who agreed
  (`application_by`); whether it holds now, so the network admits the application (`holds`); and
  the environment template that gave it with a copy of the service in a pull request preview, its
  name marked when it is removed (`from_template`, D-188), or nil.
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
          hosts: [String.t()],
          application_side: application_side(),
          application_by: String.t() | nil,
          holds: boolean(),
          from_template: String.t() | nil
        }

  @typedoc "Whether a service agreement needs the application's side, and whether it is given."
  @type application_side :: :not_needed | :waiting | :agreed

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
  are, or, for an application's tab, `ehos.release.approve`, who gives its side: for a utility
  service, the
  applications that ask for it there or are agreed to; for an application, the services it asks
  for there or is agreed for. In the order of the other side's name. The hosts are those of the
  service's version in force in this environment only.
  """
  @spec requests(Scope.t() | nil, Application.t(), Environment.t()) ::
          {:ok, [request()]} | {:error, :forbidden}
  def requests(scope, %Application{} = application, %Environment{} = environment) do
    at = {:application, application.id, environment.id}
    person = scope && scope.person

    if Enum.any?(reading(application), &Authority.allowed?(person, &1, at)),
      do: {:ok, read_requests(application, environment)},
      else: {:error, :forbidden}
  end

  @doc """
  What the tab of `environment` of the utility service `service` shows of its callers, as
  `requests/3` lists them, without its check of who reads: for the review of a promotion of the
  service, which names to its reader only the callers they may see (D-132).
  """
  @spec requests_of(Application.t(), Environment.t()) :: [request()]
  def requests_of(%Application{kind: :service} = service, %Environment{} = environment),
    do: read_requests(service, environment)

  # A person who approves an application's releases there gives its side, so reads its tab; one who
  # approves a utility service's reads none of its callers, which they may not open (D-132).
  defp reading(%Application{kind: :service}), do: [@deploy, @register]
  defp reading(%Application{}), do: [@deploy, @register, @approve]

  defp read_requests(application, environment) do
    asked = asked(environment_id: environment.id)
    deployed = deployed(environment_id: environment.id)
    agreements = Repo.all(agreements_query(application, environment))
    origins = origins(agreements)

    labels =
      agreements
      |> Enum.flat_map(fn {g, _s, _a} -> [g.agreed_by_id, g.application_agreed_by_id] end)
      |> Enum.reject(&is_nil/1)
      |> Principals.labels()

    agreed =
      Map.new(agreements, fn {g, service, caller} ->
        {{service.name, caller.id}, {g, service, caller}}
      end)

    pairs =
      agreed
      |> Map.new(fn {key, {_g, service, caller}} -> {key, {service.id, caller}} end)
      |> Map.merge(asking(application, environment, asked))

    hosts =
      pairs
      |> Enum.flat_map(fn {_key, {service_id, _caller}} ->
        if is_binary(service_id), do: [{service_id, environment.id}], else: []
      end)
      |> Enum.uniq()
      |> Applications.egress_in_force()

    pairs
    |> Enum.map(fn {{service_name, caller_id} = key, {service_id, caller}} ->
      agreement = with {g, _s, _a} <- Map.get(agreed, key), do: g
      asks = MapSet.member?(asked, {caller_id, environment.id, service_name})
      its_hosts = Map.get(hosts, {service_id, environment.id}, [])
      side = application_side(agreement, its_hosts)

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
        hosts: its_hosts,
        application_side: side,
        application_by:
          agreement && agreement.application_agreed_by_id &&
            label(labels, agreement.application_agreed_by_id),
        holds: agreement != nil and asks and side != :waiting,
        from_template: origin(agreement, origins)
      }
    end)
    |> Enum.sort_by(&if(application.kind == :service, do: &1.application, else: &1.service))
  end

  defp origin(nil, _origins), do: nil
  defp origin(%Agreement{from_template_id: id}, origins), do: Map.get(origins, id)

  # D-188: the environment templates that gave agreements, by id, as each names it, in one query.
  defp origins(agreements) do
    case for({g, _s, _a} <- agreements, g.from_template_id, uniq: true, do: g.from_template_id) do
      [] -> %{}
      ids -> Map.new(Templates.by_ids(ids), &{&1.id, Templates.origin(&1)})
    end
  end

  # A utility service is asked for by the applications whose deployment in force there names it;
  # an application asks for the services its own names, registered as one or not.
  defp asking(%Application{kind: :service} = service, environment, asked) do
    callers =
      for {caller_id, environment_id, name} <- asked,
          environment_id == environment.id and name == service.name,
          do: caller_id

    Map.new(
      Applications.get_applications(callers),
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
        Applications.get_services_by_name(names),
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

  # D-175: the application's side is needed where the service names a host, and only then; it is
  # given for the hosts it agreed to, so hosts in force that are not those make it wait again,
  # whatever path put them in force. A promotion keeps the sides it covered equal to the hosts it
  # puts in force (`agreed_by_promotion/4`, `narrowed_by_promotion/4`).
  defp application_side(_agreement, []), do: :not_needed

  defp application_side(%Agreement{application_agreed_at: %DateTime{}} = agreement, hosts),
    do: if(same_hosts?(hosts, agreement.application_hosts), do: :agreed, else: :waiting)

  defp application_side(_agreement, _hosts), do: :waiting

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

  # The newest deployment in force of each utility service in each environment not removed, as the
  # entry and port of its first entry, or nil when it serves none: the spec its object carries, from
  # which the operator writes the entry's Service and the callers' rule.
  defp deployed(where) do
    from(d in "deployments",
      join: a in Application,
      on: a.id == d.application_id,
      join: e in Environment,
      on: e.id == d.environment_id,
      where: d.state in @in_force and is_nil(e.removed_at) and a.kind == :service,
      order_by: [desc: d.inserted_at],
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

  defp filtered(query, environment_id: id),
    do: from([d] in query, where: d.environment_id == type(^id, :binary_id))

  defp filtered(query, environment_ids: ids),
    do: from([d] in query, where: d.environment_id in type(^ids, {:array, :binary_id}))

  defp address(%{"name" => entry, "port" => port}) when is_binary(entry) and is_integer(port),
    do: %{entry: entry, port: port}

  defp address(_serve), do: nil

  @doc """
  Every service agreement that holds (D-175): given and not withdrawn, in an environment not
  removed, while a deployment of the application in force there asks for the service, and, where
  the service's version in force there names a host outside, once the application's side has
  agreed. Each with the
  address of the service there, from its newest deployment in force, or nil when it has none or
  serves nothing: such a service agreement still admits the application, and gives it no address.
  The governance plane writes them into the objects of both sides' deployments.
  """
  @spec holding() :: [holding()]
  def holding do
    pairs =
      Repo.all(
        from g in Agreement,
          join: e in assoc(g, :environment),
          where: is_nil(g.withdrawn_at) and is_nil(e.removed_at),
          distinct: true,
          select: {g.service_id, g.environment_id}
      )

    holding(pairs)
  end

  # Each try's last read of the hosts is the next try's first.
  defp consistent(pairs, tries),
    do: consistent(pairs, Applications.egress_in_force(pairs), tries)

  defp consistent(pairs, before, tries) do
    given = given()
    after_given = Applications.egress_in_force(pairs)

    if before == after_given or tries == 1,
      do: {after_given, given},
      else: consistent(pairs, after_given, tries - 1)
  end

  defp given do
    Repo.all(
      from g in Agreement,
        join: s in assoc(g, :service),
        join: a in assoc(g, :application),
        join: e in assoc(g, :environment),
        where: is_nil(g.withdrawn_at) and is_nil(e.removed_at),
        select: {g, s.name, a.name}
    )
  end

  # The poller asks each pass: where no service agreement is given, nothing else is read, and the
  # deployments read are those of the environments where one is.
  defp holding([]), do: []

  # The service agreements and the hosts in force they are decided against are read as one state:
  # the hosts before and after the agreements, again until both reads agree, at most 3 times. A
  # promotion commits the hosts and the application's sides together, so agreements read between
  # two equal reads of the hosts were written for those hosts, and no caller is cut off for a pass
  # by a promotion that commits meanwhile. Equal hosts are not an unchanged state: two promotions
  # that put the same hosts back meanwhile leave their callers waiting for one pass, never admitted
  # for hosts their side did not agree to; and hosts in another order are read again. Only the
  # pairs read first are decided: a pair given since is decided on the next pass.
  defp holding(pairs) do
    {hosts, given} = consistent(pairs, 3)
    known = MapSet.new(pairs)
    given = Enum.filter(given, fn {g, _s, _a} -> {g.service_id, g.environment_id} in known end)

    where = [
      environment_ids: given |> Enum.map(fn {g, _s, _a} -> g.environment_id end) |> Enum.uniq()
    ]

    asked = asked(where)
    deployed = deployed(where)

    given
    |> Enum.filter(fn {g, service, _caller} ->
      MapSet.member?(asked, {g.application_id, g.environment_id, service}) and
        application_side(g, Map.get(hosts, {g.service_id, g.environment_id}, [])) != :waiting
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

  @typedoc "A utility service and the hosts outside its version in force names, in one environment."
  @type hosts_through :: %{service: String.t(), hosts: [String.t()]}

  @doc """
  Of the utility services `names`, those whose version in force in `environment` names a host
  outside the installation, with those hosts, in the order of their names (D-175): the hosts an
  application that calls them reaches through them there. A name that is no utility service, or
  one with no version in force there, is left out.
  """
  @spec hosts_through(Environment.t(), [String.t()]) :: [hosts_through()]
  def hosts_through(_environment, []), do: []

  def hosts_through(%Environment{} = environment, names) do
    services = Applications.get_services_by_name(Enum.uniq(names))
    hosts = Applications.egress_in_force(Enum.map(services, &{&1.id, environment.id}))

    for service <- Enum.sort_by(services, & &1.name),
        its_hosts = Map.get(hosts, {service.id, environment.id}, []),
        its_hosts != [],
        do: %{service: service.name, hosts: its_hosts}
  end

  @doc """
  What the review of a deployment or a promotion of `application` to `environment` that asks for
  the utility services `names` says of hosts (D-175): `hosts_through/2` of those that no deployment
  of the application in force there asks for yet, which the application starts to ask for. A
  service it already asks for was shown when it started to.
  """
  @spec hosts_started(Environment.t(), Application.t() | nil, [String.t()]) :: [hosts_through()]
  def hosts_started(environment, nil, names), do: hosts_through(environment, names)

  def hosts_started(%Environment{} = environment, %Application{} = application, names) do
    already =
      for {application_id, _environment_id, name} <- asked(environment_id: environment.id),
          application_id == application.id,
          do: name

    hosts_through(environment, names -- already)
  end

  @typedoc "Why a service agreement or its withdrawal was refused; each is recorded."
  @type refusal ::
          :forbidden
          | :not_found
          | :not_requested
          | :too_many_callers
          | :no_hosts
          | :hosts_changed

  @doc """
  Agrees, as a decision of `scope`, that the application `application_id` may call the utility
  service `service_id` in the environment `environment_id` (D-175).

  Refused, and recorded: `:forbidden` without `ehos.application.deploy` for the service there;
  `:not_found` when the service is not a utility service, the environment was removed, or it is an
  ephemeral environment, which belongs to one application (D-98); `:not_requested` unless a
  deployment of the application in force there asks for the service, also when the application is
  none or a utility service, so the refusal does not tell whether an application of that name
  exists (#1612); `:too_many_callers` when as many service agreements as a utility service's object can
  name, `Ehos.Cluster.max_callers/0`, are given for it there already. A service agreement already
  given is given again without a change, and recorded.
  """
  @spec agree(Scope.t() | nil, String.t(), String.t(), String.t()) ::
          {:ok, Agreement.t()} | {:error, refusal()}
  def agree(scope, service_id, application_id, environment_id) do
    given = {service_id, application_id, environment_id}

    decide(
      scope,
      "service.agree",
      :service,
      given,
      fn service, caller, environment ->
        cond do
          not requested?(service, caller, environment) -> {:error, :not_requested}
          full?(service, caller, environment) -> {:error, :too_many_callers}
          true -> {:ok, insert(scope, service, caller, environment)}
        end
      end,
      :not_requested
    )
  end

  @doc """
  Withdraws, as a decision of `scope`, the service agreement that the application may call the
  utility service in the environment (D-175). Refused, and recorded, as `agree/4` is, and as
  `:not_found` when none is given, also when the application is none or a utility service. The
  application opens no new connection to the service once the operator writes the service's rule
  again.
  """
  @spec withdraw(Scope.t() | nil, String.t(), String.t(), String.t()) ::
          {:ok, Agreement.t()} | {:error, refusal()}
  def withdraw(scope, service_id, application_id, environment_id) do
    decide(scope, "service.withdraw", :service, {service_id, application_id, environment_id}, fn
      service, caller, environment ->
        case agreement(service.id, caller.id, environment.id) do
          nil -> {:error, :not_found}
          agreement -> {:ok, withdrawn(agreement)}
        end
    end)
  end

  @doc """
  Agrees, as a decision of `scope`, for the application's side of the service agreement that the
  application `application_id` may call the utility service `service_id` in the environment
  `environment_id` (D-175): that what the application sends the service may reach `shown`, the hosts
  outside the installation the person was shown, each `host:port`, which are those the service's
  version in force there names. The audit record keeps those hosts. The service agreement holds
  from then on, while the application asks.

  Refused, and recorded: `:forbidden` without `ehos.release.approve` for the application there;
  `:not_found` as `withdraw/4` is, when no service agreement is given; `:no_hosts` when the
  service's version in force there names no host, so the service's side alone holds;
  `:hosts_changed` when `shown` are not the hosts in force there, so nobody agrees to a host they
  were not shown. An
  application's side already given for every host in force is given again without a change, and
  recorded; one given for other hosts is given again for the hosts in force now.
  """
  @spec agree_for_application(Scope.t() | nil, String.t(), String.t(), String.t(), term()) ::
          {:ok, Agreement.t()} | {:error, refusal()}
  def agree_for_application(scope, service_id, application_id, environment_id, shown) do
    given = {service_id, application_id, environment_id}

    decide(scope, "service.agree_application", :application, given, fn
      service, caller, environment ->
        with {:ok, agreement, hosts} <- with_hosts(service, caller, environment),
             :ok <- as_shown(shown, hosts) do
          {:ok, application_agreed(agreement, scope.person.id, hosts), hosts: hosts}
        end
    end)
  end

  @doc """
  Withdraws, as a decision of `scope`, the application's side of the service agreement (D-175),
  for someone who holds `ehos.release.approve` for the application there. The service's side stays;
  the service agreement holds again once the application's side agrees again. Refused, and
  recorded, as `agree_for_application/5` is, and as `:not_found` when the application's side is
  not given. It is withdrawn whatever the hosts in force are now, none included.
  """
  @spec withdraw_for_application(Scope.t() | nil, String.t(), String.t(), String.t()) ::
          {:ok, Agreement.t()} | {:error, refusal()}
  def withdraw_for_application(scope, service_id, application_id, environment_id) do
    given = {service_id, application_id, environment_id}

    decide(scope, "service.withdraw_application", :application, given, fn
      service, caller, environment ->
        case agreement(service.id, caller.id, environment.id) do
          %Agreement{application_agreed_at: %DateTime{}} = agreement ->
            hosts = agreement.application_hosts
            {:ok, application_withdrawn(agreement), hosts: hosts}

          _none ->
            {:error, :not_found}
        end
    end)
  end

  # The hosts a person agrees to are those they were shown, in any order. A version names at most
  # 32 hosts, so a longer list is refused before it is sorted under the decision's locks.
  defp as_shown(shown, hosts) do
    if is_list(shown) and length(shown) <= 32 and same_hosts?(shown, hosts),
      do: :ok,
      else: {:error, :hosts_changed}
  end

  defp same_hosts?(these, those), do: MapSet.new(these) == MapSet.new(those)

  @doc """
  Gives, inside an application's deployment to a pull request preview, the service agreement that
  `caller` may call `service` there, from the environment template's service entry (D-188, rule
  3): `agreed_by` the entry's setter, and the application's side the entry holds, agreed to
  `hosts`, the hosts the copied version names, or none where it names none. The template is its
  origin. A person never gives one in a preview, where `agree/4` refuses an environment of
  another application, so the row there is the template's, and is given again as it is now.
  Called by `Ehos.Deployments` alone, which has decided it.
  """
  @spec given_from_template(map(), Application.t(), Environment.t()) :: :ok
  def given_from_template(given, caller, environment) do
    %{service_id: _, agreed_by_id: _, from_template_id: _} = given
    now = DateTime.utc_now()

    set =
      given
      |> Map.take([
        :agreed_by_id,
        :from_template_id,
        :application_agreed_by_id,
        :application_agreed_at,
        :application_hosts
      ])
      |> Map.merge(%{withdrawn_at: nil, inserted_at: now})

    {_count, _} =
      Repo.insert_all(
        Agreement,
        [
          Map.merge(set, %{
            id: Ecto.UUID.generate(),
            service_id: given.service_id,
            application_id: caller.id,
            environment_id: environment.id
          })
        ],
        on_conflict: [set: Map.to_list(set)],
        conflict_target: [:service_id, :application_id, :environment_id]
      )

    :ok
  end

  @doc """
  Withdraws, inside an application's deployment to a pull request preview, the service agreements
  its template gave `caller` there whose services are not in `kept`: an entry removed or passed
  over no longer lets it call the copy (D-188, D-190); the ids of their services. The copy itself
  stays until its withdrawal is built.
  """
  @spec withdrawn_from_template(Application.t(), Environment.t(), [Ecto.UUID.t()]) ::
          [Ecto.UUID.t()]
  def withdrawn_from_template(caller, environment, kept) do
    {_count, withdrawn} =
      Repo.update_all(
        from(g in Agreement,
          where:
            g.application_id == ^caller.id and g.environment_id == ^environment.id and
              not is_nil(g.from_template_id) and is_nil(g.withdrawn_at) and
              g.service_id not in ^kept,
          select: g.service_id
        ),
        set: [
          withdrawn_at: DateTime.utc_now(),
          application_agreed_by_id: nil,
          application_agreed_at: nil,
          application_hosts: []
        ]
      )

    withdrawn
  end

  # The service agreement given, and the hosts the service's version in force there names.
  defp with_hosts(service, caller, environment) do
    with %Agreement{} = agreement <-
           agreement(service.id, caller.id, environment.id) || {:error, :not_found},
         [_ | _] = hosts <- hosts_in_force(service.id, environment.id) do
      {:ok, agreement, hosts}
    else
      [] -> {:error, :no_hosts}
      {:error, _reason} = refused -> refused
    end
  end

  defp hosts_in_force(service_id, environment_id),
    do:
      Map.get(
        Applications.egress_in_force([{service_id, environment_id}]),
        {service_id, environment_id},
        []
      )

  defp application_agreed(agreement, by, hosts) do
    case application_side(agreement, hosts) do
      :agreed ->
        agreement

      :waiting ->
        Repo.update!(
          Ecto.Changeset.change(agreement,
            application_agreed_by_id: by,
            application_agreed_at: DateTime.utc_now(),
            application_hosts: hosts
          )
        )
    end
  end

  defp application_withdrawn(agreement),
    do:
      Repo.update!(
        Ecto.Changeset.change(agreement,
          application_agreed_by_id: nil,
          application_agreed_at: nil,
          application_hosts: []
        )
      )

  @doc """
  The applications with a service agreement for the utility service in the environment, holding
  or not, as `%{id, name}` in the order of their names (D-175): the callers a promotion of the
  service that adds a host decides for. Read under the caller's locks: a promotion's approval takes
  the service's row, which every service agreement for it takes.
  """
  @spec callers(Ecto.UUID.t(), Ecto.UUID.t()) :: [%{id: Ecto.UUID.t(), name: String.t()}]
  def callers(service_id, environment_id) do
    Repo.all(
      from g in Agreement,
        join: a in assoc(g, :application),
        where:
          g.service_id == ^service_id and g.environment_id == ^environment_id and
            is_nil(g.withdrawn_at),
        order_by: a.name,
        select: %{id: a.id, name: a.name}
    )
  end

  @doc """
  Records, inside the approval of a promotion of the utility service that adds `adds` to the hosts
  in force in the environment, `before`, and puts `after` in force, that the approver `scope`
  agreed for the application's side of each of `callers` to the added hosts (D-175), so no caller
  is cut off by it.

  A side that covered the hosts before, because there were none or because it had agreed to each,
  now covers the added ones too, as the approver's. A side that did not cover them still waits:
  the approval agreed to the added hosts, not to those before. Returns the ids whose side it gave,
  sorted. Only `Ehos.Promotions`' approval calls it, once it has checked that the approver holds
  `ehos.release.approve` there for each application.
  """
  @spec agreed_by_promotion(Scope.t(), Ecto.UUID.t(), Ecto.UUID.t(), %{
          before: [String.t()],
          adds: [String.t()],
          after: [String.t()],
          callers: [Ecto.UUID.t()]
        }) :: [Ecto.UUID.t()]
  def agreed_by_promotion(_scope, _service_id, _environment_id, %{callers: []}), do: []

  def agreed_by_promotion(%Scope{person: person}, service_id, environment_id, added) do
    now = DateTime.utc_now()

    Repo.all(
      from g in Agreement,
        where:
          g.service_id == ^service_id and g.environment_id == ^environment_id and
            g.application_id in ^added.callers and is_nil(g.withdrawn_at)
    )
    |> Enum.filter(&(application_side(&1, added.before) != :waiting))
    |> Enum.map(fn agreement ->
      # The hosts in force once it is approved, as a side agreed by a person holds them: a host
      # the promoted version drops is not kept agreed to.
      hosts = Enum.sort(Enum.uniq(added.after))

      Repo.update!(
        Ecto.Changeset.change(agreement,
          application_agreed_by_id: person.id,
          application_agreed_at: now,
          application_hosts: hosts
        )
      ).application_id
    end)
    |> Enum.sort()
  end

  @typedoc """
  A service agreement whose application's side a person may give or withdraw: the service, the
  application and the environment, the hosts, and whether the application's side is given.
  """
  @type for_approval :: %{
          service: String.t(),
          service_id: Ecto.UUID.t(),
          application: String.t(),
          application_id: Ecto.UUID.t(),
          environment: Environment.t(),
          hosts: [String.t()],
          application_side: :waiting | :agreed,
          application_by: String.t() | nil
        }

  @doc """
  The service agreements given, not withdrawn, in environments not removed, for a utility service
  whose version in force there names a host, of each application for which `scope` holds
  `ehos.release.approve` there (D-175): those whose application's side waits first, then those
  given, each in the order of the environment's, the application's and the service's names.
  """
  @spec for_approver(Scope.t() | nil) :: [for_approval()]
  def for_approver(%Scope{person: %{} = person}) do
    held = Authority.scopes(person, @approve)

    given =
      from(g in Agreement,
        join: s in assoc(g, :service),
        join: a in assoc(g, :application),
        join: e in assoc(g, :environment),
        where: is_nil(g.withdrawn_at) and is_nil(e.removed_at),
        select: {g, s.name, a.name, e}
      )
      |> of_applications(held)
      |> Repo.all()
      |> Enum.filter(fn {g, _s, _a, _e} ->
        Enum.any?(
          held,
          &Authority.contains?(&1, {:application, g.application_id, g.environment_id})
        )
      end)

    hosts =
      given
      |> Enum.map(fn {g, _s, _a, _e} -> {g.service_id, g.environment_id} end)
      |> Enum.uniq()
      |> Applications.egress_in_force()

    labels =
      given
      |> Enum.map(fn {g, _s, _a, _e} -> g.application_agreed_by_id end)
      |> Enum.reject(&is_nil/1)
      |> Principals.labels()

    for {g, service, caller, environment} <- given,
        its_hosts = Map.get(hosts, {g.service_id, g.environment_id}, []),
        its_hosts != [] do
      %{
        service: service,
        service_id: g.service_id,
        application: caller,
        application_id: g.application_id,
        environment: environment,
        hosts: its_hosts,
        application_side: application_side(g, its_hosts),
        application_by: g.application_agreed_by_id && label(labels, g.application_agreed_by_id)
      }
    end
    |> Enum.sort_by(
      &{&1.application_side != :waiting, &1.environment.name, &1.application, &1.service}
    )
  end

  def for_approver(_scope), do: []

  @doc """
  Records, inside the approval of a promotion of the utility service that adds no host but drops
  some of `before`, the hosts in force there, to put `promoted` in force, that each side that agreed
  to `before` now agrees to `promoted`, a part of them (D-175). It agrees to nothing new, so it needs
  nothing of the callers; a host the promoted version drops is no longer agreed to, and a later
  deployment that names it again waits for the application's side. Only `Ehos.Promotions`'
  approval calls it.
  """
  @spec narrowed_by_promotion(Ecto.UUID.t(), Ecto.UUID.t(), [String.t()], [String.t()]) :: :ok
  def narrowed_by_promotion(service_id, environment_id, before, promoted) do
    Repo.all(
      from g in Agreement,
        where:
          g.service_id == ^service_id and g.environment_id == ^environment_id and
            is_nil(g.withdrawn_at) and not is_nil(g.application_agreed_at)
    )
    |> Enum.filter(&(application_side(&1, before) == :agreed))
    |> Enum.each(
      &Repo.update!(Ecto.Changeset.change(&1, application_hosts: Enum.sort(Enum.uniq(promoted))))
    )
  end

  # Only the rows of the applications the scopes reach, read from the database; each scope's
  # environment is checked after.
  defp of_applications(query, held) do
    if :platform in held do
      query
    else
      ids = for scope <- held, tuple_size(scope) >= 2, uniq: true, do: elem(scope, 1)
      from([g] in query, where: g.application_id in ^ids)
    end
  end

  # Marked, not deleted. Two withdrawals take the application's row one after the other, so the
  # second reads it withdrawn already, and is refused as one with no service agreement.
  defp withdrawn(agreement),
    do: Repo.update!(Ecto.Changeset.change(agreement, withdrawn_at: DateTime.utc_now()))

  # The decision, under the environment's shared lock, which its removal waits for (D-58), and the
  # service's and the application's rows, which a deployment of each takes, in the order a
  # deployment takes them: a service agreement is decided against what is in force, and not in the
  # middle of a deployment of either. The service's row first: no decision takes an application's
  # row and then a service's, so two decisions never wait for each other. The service's side is
  # decided by whoever may deploy the service there; the application's side by whoever may approve
  # the application's releases there.
  #
  # The other side is checked last, after the environment: the service's side is refused as
  # `absent` when the caller is none, as for an application that does not ask, so a person who
  # may deploy the service there cannot tell whether an application of that name exists (#1612).
  defp decide(scope, action, side, given, decided, absent \\ :not_found) do
    ids = ids(given, side)
    {capability, at} = authorized(side, given)

    entry = [
      capability: capability,
      scope: at,
      details: details(given)
    ]

    Audit.decide(scope, action, entry, fn ->
      # D-47: before the role bindings are read, so one being removed is waited for and then seen.
      with :ok <- Authority.lock_bindings(:shared),
           :ok <- allowed(scope, capability, at),
           {service_id, application_id, environment_id} <- ids || :not_found,
           %Environment{} = environment <-
             Environments.lock_current(environment_id, :share) || :not_found,
           # A wrong-way request is refused at the first row, so no decision takes an
           # application's row before a service's.
           %Application{kind: :service} = service <- lock(service_id) || :not_found,
           caller = lock_caller(application_id),
           :ok <- own_side(side, caller),
           # D-98: an ephemeral environment belongs to one application, so it never holds both.
           true <- Environments.of_application?(environment, service_id) || :not_found,
           true <- Environments.of_application?(environment, application_id) || :not_found,
           :ok <- other_side(side, caller, absent),
           {:ok, value, more} <- with_more(decided.(service, caller, environment)) do
        # An allowed decision names the workload there of the side that decided as its subject, so
        # its record shows each service agreement given and withdrawn, and each application's side.
        workload = Workloads.get(subject(side, service, caller).id, environment.id)

        {:ok, value,
         subject_id: workload && workload.id,
         details:
           Map.merge(
             %{
               "service" => service.name,
               "application" => caller.name,
               "environment" => environment.name
             },
             Map.new(more, fn {key, said} -> {Atom.to_string(key), said} end)
           )}
      else
        :not_found -> {:error, :not_found}
        %Application{} -> {:error, :not_found}
        {:error, _reason} = refused -> refused
      end
    end)
  end

  defp lock(nil), do: nil
  defp lock(id), do: Applications.lock_application(id)

  # Only an application's row is taken as the second: two decisions with two utility services the
  # other way round would otherwise each wait for the other's.
  defp lock_caller(nil), do: nil

  defp lock_caller(id) do
    case Repo.get(Application, id) do
      %Application{kind: :application} -> Applications.lock_application(id)
      other -> other
    end
  end

  # The application's side is decided only for an application; the service is checked before.
  defp own_side(:application, %Application{kind: :application}), do: :ok
  defp own_side(:application, _caller), do: :not_found
  defp own_side(:service, _caller), do: :ok

  defp other_side(:service, %Application{kind: :application}, _absent), do: :ok
  defp other_side(:service, _caller, absent), do: {:error, absent}
  defp other_side(:application, _caller, _absent), do: :ok

  defp subject(:service, service, _caller), do: service
  defp subject(:application, _service, caller), do: caller

  # What a decision adds to its record, such as the hosts the application's side agreed to.
  defp with_more({:ok, value}), do: {:ok, value, []}
  defp with_more({:ok, value, more}), do: {:ok, value, more}
  defp with_more(refused), do: refused

  defp authorized(:service, given), do: {@deploy, at(given, 0)}
  defp authorized(:application, given), do: {@approve, at(given, 1)}

  # An event can carry any bytes: only ids in their text form are looked up, and anything else
  # names nothing. Ecto.UUID.cast/1 alone would also take sixteen raw bytes as an id.
  # The side that decides and the environment must be ids; the other side is nil when it is none.
  defp ids({service_id, application_id, environment_id} = given, side) do
    own = elem(given, if(side == :service, do: 0, else: 1))

    if id?(own) and id?(environment_id),
      do: {id_or_nil(service_id), id_or_nil(application_id), String.downcase(environment_id)}
  end

  defp id_or_nil(id), do: if(id?(id), do: String.downcase(id))

  defp id?(id), do: is_binary(id) and byte_size(id) == 36 and Ecto.UUID.cast(id) != :error

  # Where the decision is authorized: the side that decides, the service (0) or the application
  # (1), in the environment, as far as their ids name them, so that a person who may decide for that
  # side there hears how the other side, when it is none, is refused. The other side's id takes no
  # part: whoever may decide for one side there decides for any other.
  defp at(given, side) do
    id = elem(given, side)
    environment_id = elem(given, 2)

    cond do
      id?(id) and id?(environment_id) ->
        {:application, String.downcase(id), String.downcase(environment_id)}

      id?(id) ->
        {:application, String.downcase(id)}

      true ->
        :platform
    end
  end

  # #1689: by name, each the application's or the environment's when it is one, as an allowed
  # decision names them, so a refusal does not tell whether an application of that name exists.
  defp details({service_id, application_id, environment_id}),
    do: %{
      "service" => Audit.given(Applications.as_named(service_id)),
      "application" => Audit.given(Applications.as_named(application_id)),
      "environment" => Audit.given(Environments.as_named(environment_id))
    }

  defp allowed(scope, capability, at) do
    if Authority.allowed?(scope && scope.person, capability, at),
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
            # D-175: given again, it needs the application's side again.
            update: [
              set: [
                withdrawn_at: nil,
                agreed_by_id: ^scope.person.id,
                inserted_at: ^now,
                application_agreed_by_id: nil,
                application_agreed_at: nil,
                application_hosts: []
              ]
            ]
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
