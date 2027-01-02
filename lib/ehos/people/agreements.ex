defmodule Ehos.People.Agreements do
  @moduledoc """
  Records a people manager's agreement that an application's workload may read the company's
  people, in one environment (D-81).

  A workload asks in the `needs.people` of its `ehos.yaml`, in one of two forms: `read`, for
  everyone in the company, or, from `ehos.yaml/v9`, two parts (D-259, `Ehos.People.Parts`): whose
  people it lists, and whether it may check what they may do in it. An agreement has the same two
  parts, and may give less than is asked. Asking is not having: what holds is, for each part, the
  lower of what is agreed and what the active deployment there asks (`reading/2`). The
  deployment that asks is not held for the agreement, as sign-in agreements do not hold one.

  - `requests/1` lists, for the people page, each application and environment where a deployment
    in force asks, and each agreement given, asked for or no longer;
  - `status/3` says, for the application's environment tab, whether it asks there and is agreed;
  - `asked/1` says what a deployment's spec asks, and `asked/2` what the deployments in force
    there ask;
  - `agree/4` records an agreement, or changes its parts, for someone who holds
    `ehos.people.manage` at the platform, and to nothing wider than the deployments in force ask;
  - `withdraw/3` withdraws one, for the same people, and keeps its row marked withdrawn. It takes
    effect at the workload's next call, since `reading/2` is asked at each one;
  - `give_from_template/4` records the agreement an ephemeral environment gets from its
    environment template, and `any?/2` says whether one was given or withdrawn
    there, which keeps the template's from coming back.

  An agreement is keyed by the application's and the environment's ids, so an environment created
  again under a removed one's name inherits none. Each agreement and withdrawal is a decision in
  the audit record, allowed or refused.
  """

  import Ecto.Query, only: [from: 2]

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Environments
  alias Ehos.Environments.{Environment, Templates}
  alias Ehos.People.{Agreement, Parts}
  alias Ehos.Principals
  alias Ehos.Repo
  alias Ehos.Workloads

  @manage "ehos.people.manage"
  @deploy "ehos.application.deploy"
  @register "ehos.application.register"

  # `Ehos.Deployments` is a context above this one, which gives the agreement an ephemeral
  # environment gets from its template: its table is named here, not its schema. The states in
  # force, as `Ehos.Deployments.Deployment.in_force/0` names them, are literal in the queries for
  # the partial indexes on them.
  @in_force ["pending", "activating", "active"]

  # The two keys of a deployment's spec that say what it asks of the people, not the whole spec,
  # which holds its events with their fields and is read at each call of an application (#2895).
  # Each key stays absent when it is: a null `peopleAccess` asks nothing, and with none
  # `people: read` asks for everyone.
  defmacrop asking_keys(spec) do
    quote do
      fragment(
        "(SELECT coalesce(jsonb_object_agg(key, value), '{}') FROM jsonb_each(?) WHERE key IN ('people', 'peopleAccess'))",
        unquote(spec)
      )
    end
  end

  @typedoc """
  An application asking to read the people in an environment, or agreed to: whether a deployment
  of it in force there asks (`asks`), what the deployments in force there ask, each part the
  widest of them (`asked`, nil when none asks), and the agreement, if one is given, with who gave
  it and the environment template it came from, if it did (D-161).
  """
  @type request :: %{
          application: Application.t(),
          environment: Environment.t(),
          asks: boolean(),
          asked: Parts.t() | nil,
          agreement: Agreement.t() | nil,
          by: String.t() | nil,
          from_template: String.t() | nil
        }

  @doc """
  What the people page lists, for someone who holds `ehos.people.manage` at the platform: each
  application asking or agreed to, in an environment not removed, in the order of the
  application's and then the environment's name.
  """
  @spec requests(Scope.t() | nil) :: {:ok, [request()]} | {:error, :forbidden}
  def requests(scope) do
    if Authority.allowed?(scope && scope.person, @manage, :platform),
      do: {:ok, read_requests(asking_query(), agreements_query())},
      else: {:error, :forbidden}
  end

  @doc """
  What `application`'s tab of `environment` shows of reading the people, for someone who holds
  `ehos.application.deploy` or `ehos.application.register` for it there, as the tab's deployments
  are: the request and its agreement, or nil when it neither asks nor is agreed to there.
  """
  @spec status(Scope.t() | nil, Application.t(), Environment.t()) ::
          {:ok, request() | nil} | {:error, :forbidden}
  def status(scope, %Application{id: id} = application, %Environment{id: environment_id}) do
    at = {:application, id, environment_id}
    person = scope && scope.person

    if Authority.allowed?(person, @deploy, at) or Authority.allowed?(person, @register, at) do
      asking =
        from [d] in asking_query(), where: d.application_id == type(^application.id, :binary_id)

      asking = from [d] in asking, where: d.environment_id == type(^environment_id, :binary_id)
      agreed = from [g] in agreements_query(), where: g.application_id == ^application.id
      agreed = from [g] in agreed, where: g.environment_id == ^environment_id

      {:ok, asking |> read_requests(agreed) |> List.first()}
    else
      {:error, :forbidden}
    end
  end

  # D-81: an application asks while a deployment of it in force there asks: the active one, or one
  # on its way to replace it, so a request is seen from the deployment's decision.
  defp asking_query do
    from d in "deployments",
      join: a in Application,
      on: a.id == d.application_id,
      join: e in Environment,
      on: e.id == d.environment_id,
      where:
        d.state in @in_force and is_nil(e.removed_at) and
          fragment("?->>'people' = 'read'", d.spec),
      select: {a, e, asking_keys(d.spec)}
  end

  defp agreements_query do
    from g in Agreement,
      join: a in assoc(g, :application),
      join: e in assoc(g, :environment),
      left_join: t in assoc(g, :from_template),
      where: is_nil(e.removed_at) and is_nil(g.withdrawn_at),
      preload: [from_template: t],
      select: {{a, e}, g}
  end

  # Keyed by the ids: an application and an environment are the same whichever query loaded them.
  defp read_requests(asking, agreements) do
    asking = asking |> Repo.all() |> Enum.reduce(%{}, &widest_asked/2)
    agreements = Repo.all(agreements)

    labels =
      agreements |> Enum.map(fn {_pair, g} -> g.agreed_by_id end) |> Principals.labels()

    agreed = Map.new(agreements, fn {{a, e}, g} -> {{a.id, e.id}, {{a, e}, g}} end)

    asking
    |> Map.new(fn {key, {pair, _asked}} -> {key, pair} end)
    |> Map.merge(Map.new(agreed, fn {key, {pair, _g}} -> {key, pair} end))
    |> Enum.sort_by(fn {_key, {application, environment}} ->
      {application.name, environment.name}
    end)
    |> Enum.map(fn {key, {application, environment}} ->
      agreement = with {_pair, g} <- Map.get(agreed, key), do: g
      asked = with {_pair, asked} <- Map.get(asking, key), do: asked

      %{
        application: application,
        environment: environment,
        asks: asked != nil,
        asked: asked,
        agreement: agreement,
        by: agreement && label(labels, agreement.agreed_by_id),
        from_template: agreement && Templates.origin(agreement.from_template)
      }
    end)
  end

  # What the deployments in force of one application in one environment ask, together.
  defp widest_asked({application, environment, spec}, asking) do
    case asked(spec) do
      nil ->
        asking

      parts ->
        Map.update(
          asking,
          {application.id, environment.id},
          {{application, environment}, parts},
          fn {pair, before} -> {pair, Parts.widest(before, parts)} end
        )
    end
  end

  defp label(labels, id) do
    case Map.fetch(labels, id) do
      {:ok, %{label: label}} -> label
      :error -> nil
    end
  end

  @typedoc "Why an agreement or a withdrawal was refused; each is recorded."
  @type refusal :: :forbidden | :not_found | :not_requested | :wider_than_asked | :invalid

  @doc """
  Agrees, as a decision of `scope`, how far the workload of the application `application_id` in the
  environment `environment_id` may read the company's people (D-81, D-259). `named` holds the parts
  as `Ehos.People.Parts.named/1` reads them. An agreement that stands there is changed to them, so
  raising or lowering one is agreeing again, and it becomes this person's.

  A request that names no part, as an `ehosctl` older than the parts sends it, changes neither part
  of an agreement that stands, and makes one from an environment template this person's, unless a
  part of it is wider than asked, which is refused as when it is named. Where none
  stands, it agrees to the whole company with no check, only if a deployment in force there asks
  `people: read`.

  Refused, and recorded: `:forbidden` without `ehos.people.manage` at the platform; `:not_found`
  when the application is not one, the environment was removed, or it is another application's
  ephemeral environment (D-98, #654); `:not_requested` unless a deployment of the application in
  force there asks, as `requests/1` says; `:wider_than_asked` for a part wider than each of them
  asks, one still rolling out included, though what the active one asks bounds what holds;
  `:invalid` for anything that is not the two parts, and for a request that names none where that
  agrees to nothing.
  """
  @spec agree(Scope.t() | nil, String.t(), String.t(), map()) ::
          {:ok, Agreement.t()} | {:error, refusal()}
  def agree(scope, application_id, environment_id, named \\ %{}) do
    named = Parts.named(named)

    # What a refusal records: the parts asked for, when they are parts.
    details = Parts.details(named)

    decide(
      scope,
      "people.agree",
      application_id,
      environment_id,
      details,
      &agree_decided(scope, &1, &2, named)
    )
  end

  defp agree_decided(_scope, _application, _environment, {:error, :invalid}),
    do: {:error, :invalid}

  defp agree_decided(scope, application, environment, {:ok, named}) do
    standing = agreement(application.id, environment.id)
    specs = specs_in_force(application.id, environment.id)

    case to_agree(named, standing, specs) do
      :as_it_stands -> {:ok, standing}
      %Parts{} = parts -> {:ok, give(scope, application, environment, parts)}
      reason -> {:error, reason}
    end
  end

  # The parts to give, for those `named`, the agreement that stands and the specs in force.
  defp to_agree(named, standing, specs) do
    case widest(specs) do
      nil -> :not_requested
      asked -> to_agree(named, standing, asked, specs)
    end
  end

  defp to_agree(nil, nil, _asked, specs) do
    if Enum.any?(specs, &asks_for_everyone?/1), do: Parts.company(), else: :invalid
  end

  defp to_agree(nil, %Agreement{from_template_id: nil}, _asked, _specs), do: :as_it_stands
  # D-161, rule 6: one from an environment template becomes this person's, so it reads whoever
  # deploys. It has nothing wider than asked, as one whose parts are named.
  defp to_agree(nil, %Agreement{} = standing, asked, specs),
    do: to_agree(Parts.of(standing), standing, asked, specs)

  defp to_agree(%Parts{} = named, _standing, asked, _specs),
    do: if(Parts.within?(named, asked), do: named, else: :wider_than_asked)

  @doc """
  Withdraws, as a decision of `scope`, the agreement that the application's workload may read the
  people in the environment (D-81), both of its parts. Refused, and recorded, as `agree/4` is, and
  as `:not_found` when no agreement is given. Its next call is refused.
  """
  @spec withdraw(Scope.t() | nil, String.t(), String.t()) ::
          {:ok, Agreement.t()} | {:error, refusal()}
  def withdraw(scope, application_id, environment_id) do
    decide(scope, "people.withdraw", application_id, environment_id, %{}, fn application,
                                                                             environment ->
      case agreement(application.id, environment.id) do
        nil ->
          {:error, :not_found}

        agreement ->
          withdrawn(agreement)
      end
    end)
  end

  # Marked, not deleted. Two withdrawals take the application's row one after the other, so the
  # second reads it withdrawn already, and is refused as one with no agreement.
  defp withdrawn(agreement),
    do: {:ok, Repo.update!(Ecto.Changeset.change(agreement, withdrawn_at: DateTime.utc_now()))}

  # The decision, under the environment's shared lock, which its removal waits for (D-58), and the
  # application's row, which a deployment of it takes, in the order a deployment takes them: an
  # agreement is decided against what is in force, and not in the middle of a deployment of it.
  defp decide(scope, action, application_id, environment_id, asked, decided) do
    ids = ids(application_id, environment_id)

    entry = [
      capability: @manage,
      scope: at(ids),
      details: Map.merge(details(application_id, environment_id), asked)
    ]

    Audit.decide(scope, action, entry, fn ->
      with :ok <- allowed(scope),
           {application_id, environment_id} <- ids || :not_found,
           %Environment{} = environment <-
             Environments.lock_current(environment_id, :share) || :not_found,
           %Application{} = application <-
             Applications.lock_application(application_id) || :not_found,
           # D-98, #654: another application's preview is none of this one's, however named.
           true <- Environments.of_application?(environment, application.id) || :not_found,
           {:ok, value} <- decided.(application, environment) do
        # An allowed decision names the workload it is for as its subject, so the workload's record
        # shows each agreement and withdrawal; a refused one is found by the application's scope.
        workload = Workloads.get(application.id, environment.id)

        {:ok, value,
         subject_id: workload && workload.id,
         details:
           Map.merge(Parts.details(Parts.of(value)), %{
             "application" => application.name,
             "environment" => environment.name
           })}
      else
        :not_found -> {:error, :not_found}
        refused -> refused
      end
    end)
  end

  # An event can carry any bytes: only ids in their text form are looked up, and anything else
  # names nothing. Ecto.UUID.cast/1 alone would also take sixteen raw bytes as an id.
  defp ids(application_id, environment_id) do
    if id?(application_id) and id?(environment_id),
      do: {String.downcase(application_id), String.downcase(environment_id)}
  end

  defp id?(id), do: is_binary(id) and byte_size(id) == 36 and Ecto.UUID.cast(id) != :error

  defp at({application_id, environment_id}), do: {:application, application_id, environment_id}
  defp at(nil), do: :platform

  # #1689: by name, the application's when it is one, so a refusal does not tell whether it is.
  defp details(application_id, environment_id),
    do: %{
      "application" => Audit.given(Applications.as_named(application_id)),
      "environment" => Audit.given(Environments.as_named(environment_id))
    }

  defp allowed(scope) do
    if Authority.allowed?(scope && scope.person, @manage, :platform),
      do: :ok,
      else: {:error, :forbidden}
  end

  # Given by this person, with no template, over whatever is kept there, given or withdrawn. What
  # stands was read under the application's lock, so nothing changed it since.
  defp give(scope, application, environment, %Parts{} = parts) do
    Repo.insert!(
      %Agreement{
        application_id: application.id,
        environment_id: environment.id,
        agreed_by_id: scope.person.id,
        list: parts.list,
        checks_capabilities: parts.checks_capabilities
      },
      on_conflict:
        {:replace,
         [
           :list,
           :checks_capabilities,
           :agreed_by_id,
           :withdrawn_at,
           :from_template_id,
           :inserted_at
         ]},
      conflict_target: [:application_id, :environment_id]
    )

    agreement(application.id, environment.id)
  end

  defp agreement(application_id, environment_id),
    do:
      Repo.one(
        from g in Agreement,
          where:
            g.application_id == ^application_id and g.environment_id == ^environment_id and
              is_nil(g.withdrawn_at)
      )

  @doc """
  Whether an agreement for the application `application_id` in the environment `environment_id` was
  ever given and is kept, whether it is given now or was withdrawn (D-161, rule 6).
  """
  @spec any?(Ecto.UUID.t(), Ecto.UUID.t()) :: boolean()
  def any?(application_id, environment_id),
    do:
      Repo.exists?(
        from g in Agreement,
          where: g.application_id == ^application_id and g.environment_id == ^environment_id
      )

  @doc """
  Records the agreement an ephemeral environment gets from its environment template's standing
  agreement for its application (D-161, rule 6): `parts`, agreed by `set_by_id`, who set it, with
  the template as its origin. Nothing is recorded where any agreement of the application is kept there,
  given or withdrawn. It checks no authority: `Ehos.TemplateEntries.GivenAgreement` is its one
  caller, which decides it in its transaction, under D-47's lock and the environment's row, after
  it checks the setter's authority, and records it in the audit record.
  """
  @spec give_from_template(Environment.t(), Ecto.UUID.t(), Ecto.UUID.t(), Parts.t()) ::
          Agreement.t() | nil
  def give_from_template(
        %Environment{type: :ephemeral, application_id: application_id, template_id: template_id} =
          environment,
        template_id,
        set_by_id,
        %Parts{} = parts
      )
      when is_binary(application_id) and is_binary(template_id) do
    true = Repo.in_transaction?()

    # An insert, not an update, decides against a row made since it was read: none is touched.
    {_count, given} =
      Repo.insert_all(
        Agreement,
        [
          %{
            id: Ecto.UUID.generate(),
            application_id: application_id,
            environment_id: environment.id,
            agreed_by_id: set_by_id,
            from_template_id: template_id,
            list: parts.list,
            checks_capabilities: parts.checks_capabilities,
            inserted_at: DateTime.utc_now()
          }
        ],
        on_conflict: :nothing,
        conflict_target: [:application_id, :environment_id],
        returning: true
      )

    List.first(given)
  end

  @doc """
  What a deployment's `spec` asks of the people, or nil when it asks nothing: the two parts in its
  `peopleAccess` (D-259), or, without that key, the whole company with no check. One whose
  `peopleAccess` is not such parts asks nothing, so it opens nothing.
  """
  @spec asked(map() | nil) :: Parts.t() | nil
  def asked(%{"people" => "read", "peopleAccess" => %{} = access}) do
    case Parts.named(access) do
      {:ok, parts} -> parts
      {:error, :invalid} -> nil
    end
  end

  def asked(spec), do: if(asks_for_everyone?(spec), do: Parts.company())

  @doc """
  What the deployments in force of `application_id` in `environment_id` ask of the people, each
  part the widest of them, agreed to or not; nil when none asks.
  """
  @spec asked(Ecto.UUID.t(), Ecto.UUID.t()) :: Parts.t() | nil
  def asked(application_id, environment_id),
    do: application_id |> specs_in_force(environment_id) |> widest()

  # `people: read`, the form of `ehos.yaml/v3` to `v8`: everyone in the company. One that says its
  # parts in `peopleAccess` names the list in each request, also when it asks for everyone.
  defp asks_for_everyone?(%{"people" => "read"} = spec), do: not asks_in_parts?(spec)
  defp asks_for_everyone?(_spec), do: false

  defp asks_in_parts?(%{"people" => "read", "peopleAccess" => _access}), do: true
  defp asks_in_parts?(_spec), do: false

  defp specs_in_force(application_id, environment_id) do
    Repo.all(
      from d in "deployments",
        where:
          d.application_id == type(^application_id, :binary_id) and
            d.environment_id == type(^environment_id, :binary_id) and
            d.state in @in_force and fragment("?->>'people' = 'read'", d.spec),
        select: asking_keys(d.spec)
    )
  end

  defp widest(specs) do
    specs
    |> Enum.map(&asked/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.reduce(nil, fn parts, before ->
      if before, do: Parts.widest(before, parts), else: parts
    end)
  end

  @typedoc """
  What a workload may read of the people: whether it must name the list in each request, as one
  whose active deployment asks in parts does, and what holds, nil when nothing does.
  """
  @type reading :: {names_list? :: boolean(), Parts.t() | nil}

  @doc """
  How the workload of `application_id` in `environment_id` may read the people now (D-81, D-259):
  whether it must name the list it wants, and what holds for it, as `holding/2` says. Asked at each
  of its calls, so a withdrawal refuses the next one.
  """
  @spec reading(term(), term()) :: reading()
  def reading(application_id, environment_id) do
    if id?(application_id) and id?(environment_id),
      do: reading_now(application_id, environment_id),
      else: {false, nil}
  end

  defp reading_now(application_id, environment_id) do
    case active_now(application_id, environment_id) do
      {spec, agreement} -> {asks_in_parts?(spec), lower(asked(spec), agreement)}
      # Refused whatever its form is; the form says only how the refusal is put.
      nil -> {application_id |> active_spec(environment_id) |> asks_in_parts?(), nil}
    end
  end

  defp lower(nil, _agreement), do: nil
  defp lower(%Parts{} = asked, agreement), do: Parts.lower(asked, Parts.of(agreement))

  @doc """
  What the workload of `application_id` in `environment_id` may ask of the people now (D-259): for
  each part, the lower of what is agreed and what the application's active deployment there asks.
  Nil when nothing holds: no agreement is given, it is withdrawn, the environment is removed, or
  the active deployment does not ask. For an agreement from an environment template, also while a
  deployment through a deployment identity is in force there, active or on its way, or failed since
  the active one, whose pods may still run as the same workload (D-161, rule 6). Anything but an id
  in its text form is nil.
  """
  @spec holding(term(), term()) :: Parts.t() | nil
  def holding(application_id, environment_id) do
    {_names_list?, held} = reading(application_id, environment_id)
    held
  end

  defp active_spec(application_id, environment_id) do
    Repo.one(
      from d in "deployments",
        where:
          d.application_id == type(^application_id, :binary_id) and
            d.environment_id == type(^environment_id, :binary_id) and d.state == "active",
        order_by: [desc: d.inserted_at, desc: d.id],
        limit: 1,
        select: asking_keys(d.spec)
    )
  end

  # What the active deployment there asks, by its spec's keys, with the agreement that stands for it.
  defp active_now(application_id, environment_id) do
    Repo.one(
      from g in Agreement,
        as: :agreement,
        join: e in assoc(g, :environment),
        join: d in "deployments",
        as: :active,
        on: d.application_id == g.application_id and d.environment_id == g.environment_id,
        where:
          g.application_id == ^application_id and g.environment_id == ^environment_id and
            is_nil(g.withdrawn_at) and is_nil(e.removed_at) and d.state == "active",
        where: is_nil(g.from_template_id) or not exists(pipeline_in_force()),
        # One is active; the newest decides should two ever be.
        order_by: [desc: d.inserted_at, desc: d.id],
        limit: 1,
        select: {asking_keys(d.spec), g}
    )
  end

  # D-161, rule 6: a deployment through a deployment identity in force there, active or on its way,
  # or failed after the active one was decided: its pods run as the same workload while it rolls
  # out, and while the operator takes them down again, so a template's agreement reads nothing.
  defp pipeline_in_force do
    from d in "deployments",
      where:
        d.application_id == parent_as(:agreement).application_id and
          d.environment_id == parent_as(:agreement).environment_id and
          not is_nil(d.deployed_through_id),
      where:
        d.state in @in_force or
          (d.state == "failed" and d.inserted_at > parent_as(:active).inserted_at),
      select: 1
  end
end
