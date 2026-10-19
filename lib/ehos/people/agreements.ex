defmodule Ehos.People.Agreements do
  @moduledoc """
  A people manager agreeing that an application's workload may read the company's people, in one
  environment (D-81).

  A workload asks by `needs.people: read` in its `ehos.yaml/v3`, which its deployment's spec
  carries as `people`. Asking is not having: it reads only while an agreement is recorded and its
  active deployment there still asks (`reading?/2`). The deployment that asks is not held for it,
  as D-70's sign-in agreements do not hold one.

  - `requests/1` lists, for the people page, each application and environment where a deployment
    in force asks, and each agreement given, asked for or no longer;
  - `status/3` says, for the application's environment tab, whether it asks there and is agreed;
  - `agree/3` records an agreement, for someone who holds `ehos.people.manage` at the platform,
    and only to a request a deployment in force makes;
  - `withdraw/3` removes one, for the same people. It takes effect at the workload's next call,
    since `reading?/2` is asked at each one (D-81).

  An agreement is keyed by the application's and the environment's ids, so an environment created
  again under a removed one's name inherits none. Each agreement and withdrawal is a decision in
  the audit record, allowed or refused (D-39).
  """

  import Ecto.Query, only: [from: 2]

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.People.Agreement
  alias Ehos.Repo
  alias Ehos.Workloads

  @manage "ehos.people.manage"
  @deploy "ehos.application.deploy"
  @register "ehos.application.register"

  # Literal in the queries, as in Ehos.Deployments, for the partial indexes on these states.
  @in_force Deployment.in_force()

  @typedoc """
  An application asking to read the people in an environment, or agreed to: whether a deployment
  of it in force there asks (`asks`), and the agreement, if one is given, with who gave it.
  """
  @type request :: %{
          application: Application.t(),
          environment: Environment.t(),
          asks: boolean(),
          agreement: Agreement.t() | nil,
          by: String.t() | nil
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
      asking = from [d] in asking_query(), where: d.application_id == ^application.id
      asking = from [d] in asking, where: d.environment_id == ^environment_id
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
    from d in Deployment,
      join: a in assoc(d, :application),
      join: e in assoc(d, :environment),
      where:
        d.state in @in_force and is_nil(e.removed_at) and
          fragment("?->>'people' = 'read'", d.spec),
      select: {a, e}
  end

  defp agreements_query do
    from g in Agreement,
      join: a in assoc(g, :application),
      join: e in assoc(g, :environment),
      where: is_nil(e.removed_at),
      select: {{a, e}, g}
  end

  # Keyed by the ids: an application and an environment are the same whichever query loaded them.
  defp read_requests(asking, agreements) do
    asking = Map.new(Repo.all(asking), fn {a, e} -> {{a.id, e.id}, {a, e}} end)
    agreements = Repo.all(agreements)

    labels =
      agreements |> Enum.map(fn {_pair, g} -> g.agreed_by_id end) |> Accounts.principal_labels()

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
        by: agreement && label(labels, agreement.agreed_by_id)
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
      if requested?(application, environment),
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
          Repo.delete!(agreement)
          {:ok, agreement}
      end
    end)
  end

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

  defp details(application_id, environment_id),
    do: %{
      "application_id" => Audit.given(application_id),
      "environment_id" => Audit.given(environment_id)
    }

  defp allowed(scope) do
    if Authority.allowed?(scope && scope.person, @manage, :platform),
      do: :ok,
      else: {:error, :forbidden}
  end

  defp requested?(application, environment) do
    Repo.exists?(
      from d in Deployment,
        where:
          d.application_id == ^application.id and d.environment_id == ^environment.id and
            d.state in @in_force and fragment("?->>'people' = 'read'", d.spec)
    )
  end

  defp insert(scope, application, environment) do
    Repo.insert!(
      %Agreement{
        application_id: application.id,
        environment_id: environment.id,
        agreed_by_id: scope.person.id
      },
      on_conflict: :nothing,
      conflict_target: [:application_id, :environment_id]
    )

    agreement(application.id, environment.id)
  end

  defp agreement(application_id, environment_id),
    do: Repo.get_by(Agreement, application_id: application_id, environment_id: environment_id)

  @doc """
  Whether the workload of `application_id` in `environment_id` may read the people now (D-81): an
  agreement is given, the environment is not removed, and the application's active deployment
  there asks. Asked at each of its calls, so a withdrawal refuses the next one. Anything but an id
  in its text form is false.
  """
  @spec reading?(term(), term()) :: boolean()
  def reading?(application_id, environment_id) do
    id?(application_id) and id?(environment_id) and reading_now?(application_id, environment_id)
  end

  defp reading_now?(application_id, environment_id) do
    Repo.exists?(
      from g in Agreement,
        join: e in assoc(g, :environment),
        join: d in Deployment,
        on: d.application_id == g.application_id and d.environment_id == g.environment_id,
        where:
          g.application_id == ^application_id and g.environment_id == ^environment_id and
            is_nil(e.removed_at) and d.state == :active and
            fragment("?->>'people' = 'read'", d.spec)
    )
  end
end
