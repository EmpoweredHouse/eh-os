defmodule Ehos.People.Agreements do
  @moduledoc """
  Records a people manager's agreement that an application's workload may read the company's
  people, in one environment (D-81).

  A workload asks by `needs.people: read` in its `ehos.yaml/v3`, which its deployment's spec
  carries as `people`. One that asks in parts, in its `ehos.yaml/v9` (D-259), reads nobody, is
  not listed and cannot be agreed to: an agreement has no parts yet. Asking is not having: it reads
  only while an agreement is recorded and its active deployment there still asks (`reading?/2`).
  The deployment that asks is not held for it, as sign-in agreements do not hold one.

  - `requests/1` lists, for the people page, each application and environment where a deployment
    in force asks, and each agreement given, asked for or no longer;
  - `status/3` says, for the application's environment tab, whether it asks there and is agreed;
  - `asks?/2` says whether a deployment in force there asks, and `asks_for_everyone?/1` whether a
    spec does;
  - `agree/3` records an agreement, for someone who holds `ehos.people.manage` at the platform,
    and only to a request a deployment in force makes;
  - `withdraw/3` withdraws one, for the same people, and keeps its row marked withdrawn. It takes
    effect at the workload's next call, since `reading?/2` is asked at each one;
  - `give_from_template/3` records the agreement an ephemeral environment gets from its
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
  alias Ehos.People.Agreement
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

  # A spec that asks in the form of `ehos.yaml/v3` to `v8`, for everyone in the company. One that
  # says its parts in `peopleAccess` (D-259) is not agreed to and reads nobody: an agreement has no
  # parts yet, so one given to it would open the whole company to a request for less.
  # `asks_for_everyone?/1` is the same rule for a spec already read: change the two together.
  defmacrop asks_for_everyone(spec) do
    quote do
      fragment(
        "(?->>'people' = 'read' AND ?->'peopleAccess' IS NULL)",
        unquote(spec),
        unquote(spec)
      )
    end
  end

  @typedoc """
  An application asking to read the people in an environment, or agreed to: whether a deployment
  of it in force there asks (`asks`), and the agreement, if one is given, with who gave it and the
  environment template it came from, if it did (D-161).
  """
  @type request :: %{
          application: Application.t(),
          environment: Environment.t(),
          asks: boolean(),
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
          asks_for_everyone(d.spec),
      select: {a, e}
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
    asking = Map.new(Repo.all(asking), fn {a, e} -> {{a.id, e.id}, {a, e}} end)
    agreements = Repo.all(agreements)

    labels =
      agreements |> Enum.map(fn {_pair, g} -> g.agreed_by_id end) |> Principals.labels()

    agreed = Map.new(agreements, fn {{a, e}, g} -> {{a.id, e.id}, {{a, e}, g}} end)

    asking
    |> Map.merge(Map.new(agreed, fn {key, {pair, _g}} -> {key, pair} end))
    |> Enum.sort_by(fn {_key, {application, environment}} ->
      {application.name, environment.name}
    end)
    |> Enum.map(fn {key, {application, environment}} ->
      agreement = with {_pair, g} <- Map.get(agreed, key), do: g

      %{
        application: application,
        environment: environment,
        asks: Map.has_key?(asking, key),
        agreement: agreement,
        by: agreement && label(labels, agreement.agreed_by_id),
        from_template: agreement && Templates.origin(agreement.from_template)
      }
    end)
  end

  defp label(labels, id) do
    case Map.fetch(labels, id) do
      {:ok, %{label: label}} -> label
      :error -> nil
    end
  end

  @typedoc "Why an agreement or a withdrawal was refused; each is recorded."
  @type refusal :: :forbidden | :not_found | :not_requested

  @doc """
  Agrees, as a decision of `scope`, that the workload of the application `application_id` in the
  environment `environment_id` may read the company's people (D-81).

  Refused, and recorded: `:forbidden` without `ehos.people.manage` at the platform; `:not_found`
  when the application is not one, the environment was removed, or it is another application's
  ephemeral environment (D-98, #654); `:not_requested` unless a
  deployment of the application in force there asks, as `requests/1` says. An agreement already
  given is given again without a change, and recorded.
  """
  @spec agree(Scope.t() | nil, String.t(), String.t()) ::
          {:ok, Agreement.t()} | {:error, refusal()}
  def agree(scope, application_id, environment_id) do
    decide(scope, "people.agree", application_id, environment_id, fn application, environment ->
      if asks?(application.id, environment.id),
        do: {:ok, insert(scope, application, environment)},
        else: {:error, :not_requested}
    end)
  end

  @doc """
  Withdraws, as a decision of `scope`, the agreement that the application's workload may read the
  people in the environment (D-81). Refused, and recorded, as `agree/3` is, and as `:not_found`
  when no agreement is given. Its next call is refused.
  """
  @spec withdraw(Scope.t() | nil, String.t(), String.t()) ::
          {:ok, Agreement.t()} | {:error, refusal()}
  def withdraw(scope, application_id, environment_id) do
    decide(scope, "people.withdraw", application_id, environment_id, fn application,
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
  defp decide(scope, action, application_id, environment_id, decided) do
    ids = ids(application_id, environment_id)

    entry = [
      capability: @manage,
      scope: at(ids),
      details: details(application_id, environment_id)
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
         details: %{"application" => application.name, "environment" => environment.name}}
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

  # One given by hand is kept as it is; one withdrawn, or given from an environment template, is
  # given again by this person, with no template, so it reads whoever deploys (D-161, rule 6).
  # `insert_all`, where the conflict's `where` decides: an insert that touches no row is no error.
  defp insert(scope, application, environment) do
    now = DateTime.utc_now()

    {_count, _} =
      Repo.insert_all(
        Agreement,
        [
          %{
            id: Ecto.UUID.generate(),
            application_id: application.id,
            environment_id: environment.id,
            agreed_by_id: scope.person.id,
            inserted_at: now
          }
        ],
        on_conflict:
          from(g in Agreement,
            where: not is_nil(g.withdrawn_at) or not is_nil(g.from_template_id),
            update: [
              set: [
                withdrawn_at: nil,
                agreed_by_id: ^scope.person.id,
                from_template_id: nil,
                inserted_at: ^now
              ]
            ]
          ),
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
  agreement for its application (D-161, rule 6): agreed by `set_by_id`, who set it, with the
  template as its origin. Nothing is recorded where any agreement of the application is kept there,
  given or withdrawn. It checks no authority: `Ehos.TemplateEntries.GivenAgreement` is its one
  caller, which decides it in its transaction, under D-47's lock and the environment's row, after
  it checks the setter's authority, and records it in the audit record.
  """
  @spec give_from_template(Environment.t(), Ecto.UUID.t(), Ecto.UUID.t()) :: Agreement.t() | nil
  def give_from_template(
        %Environment{type: :ephemeral, application_id: application_id, template_id: template_id} =
          environment,
        template_id,
        set_by_id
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
  Whether a deployment in force of `application_id` in `environment_id` asks to read everyone in
  the company, agreed to or not. One that asks in parts (D-259) does not.
  """
  @spec asks?(Ecto.UUID.t(), Ecto.UUID.t()) :: boolean()
  def asks?(application_id, environment_id) do
    Repo.exists?(
      from d in "deployments",
        where:
          d.application_id == type(^application_id, :binary_id) and
            d.environment_id == type(^environment_id, :binary_id) and
            d.state in @in_force and asks_for_everyone(d.spec)
    )
  end

  @doc """
  Whether a deployment's `spec` asks to read everyone in the company, as `asks?/2` asks it of the
  deployments in force.
  """
  @spec asks_for_everyone?(map() | nil) :: boolean()
  def asks_for_everyone?(%{"people" => "read"} = spec), do: not is_map_key(spec, "peopleAccess")
  def asks_for_everyone?(_spec), do: false

  @doc """
  Whether the workload of `application_id` in `environment_id` may read the people now (D-81): an
  agreement is given and not withdrawn, the environment is not removed, and the application's
  active deployment there asks. For an agreement from an environment template, no deployment
  through a deployment identity is in force there, active or on its way, nor failed since the
  active one, whose pods may still run as the same workload (D-161, rule 6). Asked at each of its
  calls, so a withdrawal refuses the next one. Anything but an id in its text form is false.
  """
  @spec reading?(term(), term()) :: boolean()
  def reading?(application_id, environment_id) do
    id?(application_id) and id?(environment_id) and reading_now?(application_id, environment_id)
  end

  defp reading_now?(application_id, environment_id) do
    Repo.exists?(
      from g in Agreement,
        as: :agreement,
        join: e in assoc(g, :environment),
        join: d in "deployments",
        as: :active,
        on: d.application_id == g.application_id and d.environment_id == g.environment_id,
        where:
          g.application_id == ^application_id and g.environment_id == ^environment_id and
            is_nil(g.withdrawn_at) and is_nil(e.removed_at) and d.state == "active" and
            asks_for_everyone(d.spec),
        where: is_nil(g.from_template_id) or not exists(pipeline_in_force())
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
