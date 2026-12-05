defmodule Ehos.Deployments.Parked do
  @moduledoc """
  The messages parked in an environment, which a subscriber did not take after ten deliveries,
  and a person's request to deliver them again or drop them (D-216).

  The operator keeps them in the environment's account and reports them in the environment's
  status: their event, durable consumer, id and when they were parked, never their payload. A
  person reads those of the applications whose deployments they may see there, as the events
  taken are read (`Ehos.Deployments.events_in/2`). Whoever holds `ehos.application.deploy` on
  a subscriber in the environment asks the operator to deliver again, to that durable consumer
  alone, or to drop, one of its parked messages or all of them. Each request is recorded, allowed
  or refused. An allowed one commits with its record first, and is then written on the
  environment's object, which the governance plane writes as a writer of its own; one the cluster
  did not take is written by the poller's next pass (`write_pending/0`), as D-101 does for a
  teardown. The operator does it on its next pass, and checks again that the message is that
  consumer's, and the copy the person saw.
  """

  import Ecto.Query, only: [from: 2]

  require Logger

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Deployments.ParkedRequest
  alias Ehos.Environments
  alias Ehos.Environments.{Cluster, Environment}
  alias Ehos.Repo

  @deploy Authority.capability!("ehos.application.deploy")

  @typedoc """
  What is parked in an environment, as a person may see it: how many messages in all, whether
  their stream is full, how many the operator never saw; the parked messages, those lost before
  they were parked and the requests not done yet, of the applications they may see there.
  """
  @type shown :: %{
          count: non_neg_integer(),
          full: boolean(),
          unseen: non_neg_integer(),
          messages: [Cluster.parked_message()],
          lost: [Cluster.parked_message()],
          requested: [Cluster.request()]
        }

  @typedoc "Why a request about parked messages was refused."
  @type refusal :: :forbidden | :not_found | :invalid | :not_in_force | :cluster_refused

  @doc """
  What is parked in `environment`, from the operator's report, of the applications in `visible`.
  """
  @spec shown(Cluster.status(), MapSet.t(String.t())) :: shown()
  def shown(%{parked: parked} = status, visible) do
    applications = consumers(status)
    seen? = &MapSet.member?(visible, &1.application)

    %{
      parked
      | messages: Enum.filter(parked.messages, seen?),
        lost: Enum.filter(parked.lost, seen?),
        requested:
          Enum.filter(parked.requested, &MapSet.member?(visible, applications[&1.consumer]))
    }
  end

  @doc """
  Whether `scope` may ask to deliver again or drop the parked messages of `application` in
  `environment`, as `request/3` decides.
  """
  @spec requests?(Scope.t() | nil, Application.t(), Environment.t()) :: boolean()
  def requests?(scope, %Application{id: id}, %Environment{id: environment_id}) do
    principal = Scope.principal(scope)

    principal != nil and
      Authority.allowed?(principal, @deploy, {:application, id, environment_id})
  end

  @doc """
  Asks the operator to deliver again (`"deliver"`) or drop (`"drop"`), as `attrs`'s `action`
  says, the parked message `sequence` of the durable consumer `consumer` in `environment`, or
  every one of that consumer without a sequence. A sequence must be one the operator listed of that
  consumer: the request names that copy. `scope` needs `ehos.application.deploy` on the
  consumer's application in `environment`. Answers the request decided, which reaches the cluster
  once the decision commits.
  """
  @spec request(Scope.t() | nil, Environment.t(), map()) ::
          {:ok, Cluster.request()} | {:error, refusal()}
  def request(scope, %Environment{} = environment, attrs) do
    action = action(attrs)

    details =
      %{"environment" => environment.name}
      |> Map.merge(Map.new(Map.take(attrs, ["action", "consumer", "sequence"]), &given/1))

    entry = [capability: @deploy, scope: :platform, details: details]

    Audit.decide(scope, action, entry, fn ->
      with :ok <- deploys_here(scope, environment),
           {:ok, request} <- parsed(attrs),
           {:ok, status} <- status(environment),
           {:ok, application} <- application_of(status, request.consumer),
           at = {:application, application.id, environment.id},
           :ok <- allowed(scope, at),
           :ok <- in_force(status, request),
           {:ok, request} <- copy_named(status, request) do
        request = recorded(environment, request)

        {:ok, request,
         scope: at, details: %{"application" => application.name, "request" => request.id}}
      end
    end)
    |> written(environment)
  end

  @doc """
  Writes on their environments' objects the requests whose decisions committed and that the
  cluster has not taken, the oldest first: the poller's pass calls it. A request whose
  environment's object is gone is dropped, since nothing is left for it to act on. Returns how
  many it no longer holds.
  """
  @spec write_pending() :: non_neg_integer()
  def write_pending do
    from(r in ParkedRequest,
      join: e in assoc(r, :environment),
      order_by: r.inserted_at,
      limit: 100,
      select: {e.name, r}
    )
    |> Repo.all()
    |> Enum.count(fn {name, row} -> taken(name, row) == :ok end)
  end

  @doc "The action the audit records for a request with `attrs`, and the one its caller reads for."
  @spec action(map()) :: String.t()
  def action(%{"action" => "drop"}), do: "parked_message.drop"
  def action(_attrs), do: "parked_message.deliver"

  defp given({key, value}), do: {key, Audit.given(value)}

  # Asked first, so a caller who may deploy nothing in the environment learns nothing of which
  # consumers exist there.
  defp deploys_here(scope, environment) do
    principal = Scope.principal(scope)

    if principal && Enum.any?(Authority.scopes(principal, @deploy), &reaches?(&1, environment)),
      do: :ok,
      else: {:error, :forbidden}
  end

  defp reaches?({:application, _application, environment_id}, environment),
    do: environment_id == environment.id

  defp reaches?(_platform_or_application, _environment), do: true

  # A durable consumer no grant names any more takes nothing: what is parked for it can be
  # dropped, not delivered again.
  defp in_force(_status, %{action: :drop}), do: :ok

  defp in_force(status, %{consumer: consumer}) do
    if Enum.any?(status.delivery, &(&1.consumer == consumer)),
      do: :ok,
      else: {:error, :not_in_force}
  end

  defp parsed(%{"action" => action, "consumer" => consumer} = attrs)
       when action in ["deliver", "drop"] and is_binary(consumer) and consumer != "" do
    case attrs["sequence"] do
      nil ->
        {:ok, wanted(action, consumer, nil)}

      sequence when is_integer(sequence) and sequence > 0 ->
        {:ok, wanted(action, consumer, sequence)}

      _other ->
        {:error, :invalid}
    end
  end

  defp parsed(_attrs), do: {:error, :invalid}

  defp wanted(action, consumer, sequence),
    do: %{
      action: String.to_existing_atom(action),
      consumer: consumer,
      sequence: sequence,
      parked_id: nil,
      parked_at: nil
    }

  # #2130: a sequence names a copy only while its stream lives; a stream made again counts from 1.
  # The request carries the id and the time of parking of the copy listed, and the operator acts
  # on no other.
  defp copy_named(_status, %{sequence: nil} = request), do: {:ok, request}

  defp copy_named(status, %{sequence: sequence, consumer: consumer} = request) do
    case Enum.find(status.parked.messages, &(&1.sequence == sequence and &1.consumer == consumer)) do
      nil -> {:error, :not_found}
      listed -> {:ok, %{request | parked_id: listed.id, parked_at: listed.parked_at}}
    end
  end

  defp status(environment) do
    case Environments.status(environment.name) do
      {:ok, status} -> {:ok, status}
      {:error, :not_found} -> {:error, :not_found}
      {:error, _reason} -> {:error, :cluster_refused}
    end
  end

  # The application of a durable consumer, from what the operator reported of the environment's
  # consumers and of what is parked there.
  defp application_of(status, consumer) do
    with name when is_binary(name) <- consumers(status)[consumer],
         %Application{} = application <- Applications.get_application_by_name(name) do
      {:ok, application}
    else
      _none -> {:error, :not_found}
    end
  end

  defp consumers(status) do
    (status.delivery ++ status.parked.messages ++ status.parked.lost)
    |> Enum.filter(&(is_binary(&1.consumer) and is_binary(&1.application)))
    |> Map.new(&{&1.consumer, &1.application})
  end

  defp allowed(scope, at) do
    if Authority.allowed?(Scope.principal(scope), @deploy, at),
      do: :ok,
      else: {:error, :forbidden, scope: at, details: %{"needs" => @deploy}}
  end

  defp recorded(environment, request) do
    row =
      Repo.insert!(%ParkedRequest{
        id: Ecto.UUID.generate(),
        environment_id: environment.id,
        action: request.action,
        consumer: request.consumer,
        sequence: request.sequence,
        parked_id: request.parked_id,
        parked_at: request.parked_at && DateTime.truncate(request.parked_at, :second)
      })

    Map.put(request, :id, row.id)
  end

  # #2129: the decision committed, so it stands whatever the cluster answers; one the cluster did
  # not take stays for `write_pending/0`.
  defp written({:ok, request}, environment) do
    _taken = taken(environment.name, request)
    {:ok, request}
  end

  defp written(refused, _environment), do: refused

  defp taken(name, %ParkedRequest{} = row) do
    taken(name, Map.take(row, [:id, :action, :consumer, :sequence, :parked_id, :parked_at]))
  end

  defp taken(name, request) do
    case Cluster.current().request_parked(name, request) do
      :ok ->
        forgotten(request.id)

      {:error, :not_found} ->
        Logger.warning(
          "The request #{request.id} about parked messages in #{name} is dropped: " <>
            "the environment's object is gone"
        )

        forgotten(request.id)

      {:error, reason} ->
        Logger.warning(
          "The request #{request.id} about parked messages in #{name} is on the next pass: " <>
            Ehos.Cluster.describe(reason)
        )

        :later
    end
  end

  defp forgotten(id) do
    _deleted = Repo.delete_all(from r in ParkedRequest, where: r.id == ^id)
    :ok
  end
end
