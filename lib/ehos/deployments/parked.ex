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

  import Ecto.Query, only: [from: 2, dynamic: 2, where: 2]

  require Logger

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Audit.Unrecorded
  alias Ehos.Authority
  alias Ehos.Deployments.{Locks, ParkedRequest}
  alias Ehos.Environments
  alias Ehos.Environments.{Cluster, Environment}
  alias Ehos.Repo

  @deploy Authority.capability!("ehos.application.deploy")
  # The most requests the environment's object holds that the operator has not done, as its schema
  # does.
  @requests 100
  # #2172: how long after its decision a request is still written. A pass writes one within
  # seconds. A request the cluster took, whose row EHOS stopped before deleting, is written again
  # on the next pass, and the operator skips it while it lists it as done; past this hour, it may
  # no longer, and could do it twice. The hour narrows that window; it does not close it.
  @written_within_seconds 60 * 60
  # #2432: each request reads the environment's status from the cluster. A person asks at most
  # this many in a minute in one environment, on a node; the refusals past it are not recorded.
  @requests_a_minute 30
  @minute_ms 60_000

  @typedoc """
  What is parked in an environment, as a person may see it: how many messages the applications
  they may see there have parked, whether the stream is full, how many the operator never saw; the
  parked messages, those lost before they were parked and the requests not done yet, of those
  applications. `full` and `unseen` name no application, and are of the environment.
  """
  @type shown :: %{
          count: non_neg_integer(),
          full: boolean(),
          unseen: non_neg_integer(),
          messages: [Cluster.parked_message()],
          lost: [Cluster.parked_message()],
          requested: [Cluster.requested()]
        }

  @typedoc "Why a request about parked messages was refused."
  @type refusal ::
          :forbidden
          | :not_found
          | :invalid
          | :not_in_force
          | :too_many_waiting
          | :delivery_waiting
          | :cluster_refused
          | {:rate_limited, retry_after_ms :: non_neg_integer()}

  @doc """
  What is parked in `environment`, from the operator's report, of the applications in `visible`.
  """
  @spec shown(Cluster.status(), MapSet.t(String.t())) :: shown()
  def shown(%{parked: parked} = status, visible) do
    applications = consumers(status)
    seen? = &MapSet.member?(visible, &1.application)

    messages = Enum.filter(parked.messages, seen?)

    %{
      Map.delete(parked, :counts)
      | count: count(parked, messages, visible),
        messages: messages,
        lost: Enum.filter(parked.lost, seen?),
        requested:
          Enum.filter(parked.requested, &MapSet.member?(visible, applications[&1.consumer]))
    }
  end

  # #2289: the messages of the applications a person may see; from an operator that did not count
  # each application's, those it listed.
  defp count(%{counts: nil}, messages, _visible), do: length(messages)

  defp count(%{counts: counts}, _messages, visible),
    do: counts |> Map.take(MapSet.to_list(visible)) |> Map.values() |> Enum.sum()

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
  consumer's application in `environment`, which holds fewer than #{@requests} requests the operator
  has not done. Answers the request decided, which reaches the cluster once the decision commits.

  A person asks at most #{@requests_a_minute} requests a minute in one environment on a node; past
  that, `{:rate_limited, retry_after_ms}`, counted (`Ehos.Audit.Unrecorded`) and not recorded.
  """
  @spec request(Scope.t() | nil, Environment.t(), map()) ::
          {:ok, Cluster.request()} | {:error, refusal()}
  def request(scope, %Environment{} = environment, attrs) do
    with :ok <- within_rate(scope, environment), do: decide(scope, environment, attrs)
  end

  defp within_rate(scope, environment) do
    case Scope.principal(scope) do
      nil -> :ok
      principal -> hit("parked_message:#{principal.id}:#{environment.id}")
    end
  end

  defp hit(key) do
    case Ehos.RateLimit.current().hit(key, @minute_ms, @requests_a_minute, 1) do
      {:allow, _count} ->
        :ok

      {:deny, retry_after_ms} ->
        :ok = Unrecorded.count(key)
        {:error, {:rate_limited, retry_after_ms}}
    end
  end

  defp decide(scope, environment, attrs) do
    action = action(attrs)

    details =
      %{"environment" => environment.name}
      |> Map.merge(
        Map.new(Map.take(attrs, ["action", "consumer", "sequence", "parked_id"]), &given/1)
      )

    entry = [capability: @deploy, scope: :platform, details: details]

    Audit.decide(scope, action, entry, fn ->
      with :ok <- deploys_here(scope, environment),
           {:ok, request} <- parsed(attrs),
           {:ok, status} <- status(environment),
           {:ok, application} <- application_of(status, request.consumer),
           at = {:application, application.id, environment.id},
           :ok <- allowed(scope, at),
           :ok <- in_force(status, request),
           :ok <- none_waits(status, request),
           {:ok, request} <- copy_named(status, request),
           :ok <- room(environment, status) do
        request = recorded(environment, request)

        {:ok, request,
         scope: at, details: %{"application" => application.name, "request" => request.id}}
      end
    end)
    |> written(environment)
  end

  @doc """
  Writes on their environments' objects the requests whose decisions committed and that the
  cluster has not taken, each environment's in one write, in the order they were decided: the
  poller's pass calls it. The requests of a removed environment, or of one whose object is gone,
  are dropped, since nothing is left for them to act on; so are those decided more than an hour
  before, which the log names. Returns how many it no longer holds.
  """
  @spec write_pending() :: non_neg_integer()
  def write_pending do
    expired = expired()

    # A row that passed its hour since `expired/0`, or during an earlier environment's write,
    # waits for the next pass, which drops it. A write already sent may still take a few seconds
    # past the hour: the hour is not exact.
    from(r in ParkedRequest,
      join: e in assoc(r, :environment),
      where: is_nil(e.removed_at),
      order_by: [r.inserted_at, r.id],
      select: {e, r}
    )
    |> where(^dynamic([r], not (^expired_condition())))
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.reduce(expired, fn {environment, rows}, settled ->
      settled + taken(environment, within_hour(rows))
    end)
  end

  defp within_hour(rows) do
    ids = Enum.map(rows, & &1.id)

    within =
      from(r in ParkedRequest, where: r.id in ^ids, select: r.id)
      |> where(^dynamic([r], not (^expired_condition())))
      |> Repo.all()

    Enum.filter(rows, &(&1.id in within))
  end

  # #2172: decided more than an hour before, on the database's clock, which wrote `inserted_at`.
  defp expired_condition,
    do:
      dynamic(
        [r],
        r.inserted_at <
          fragment(
            "timezone('UTC', statement_timestamp()) - make_interval(secs => ?)",
            ^@written_within_seconds
          )
      )

  defp expired do
    {count, rows} =
      Repo.delete_all(
        from(r in ParkedRequest,
          join: e in assoc(r, :environment),
          where: ^expired_condition(),
          select: {e.name, r.id}
        )
      )

    for {name, ids} <- Enum.group_by(rows, &elem(&1, 0), &elem(&1, 1)) do
      Logger.warning(
        "#{length(ids)} requests about parked messages in #{name} are dropped: EHOS did not " <>
          "see the cluster take them within an hour of their decision, and writing them now " <>
          "could do them twice (#{Enum.join(ids, ", ")})"
      )
    end

    count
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

  # D-218: while a request to deliver again to a consumer waits for room in its publisher's
  # stream, another would wait too and hold a place of the environment's 100. A drop takes no room.
  defp none_waits(_status, %{action: :drop}), do: :ok

  defp none_waits(status, %{consumer: consumer}) do
    if Enum.any?(status.parked.requested, &(&1.consumer == consumer and &1.waiting != nil)),
      do: {:error, :delivery_waiting},
      else: :ok
  end

  defp parsed(%{"action" => action, "consumer" => consumer} = attrs)
       when action in ["deliver", "drop"] and is_binary(consumer) and consumer != "" do
    with {:ok, sequence} <- sequence_given(attrs["sequence"]),
         {:ok, parked_id} <- parked_id_given(attrs["parked_id"], sequence) do
      {:ok, wanted(action, consumer, sequence, parked_id)}
    end
  end

  defp parsed(_attrs), do: {:error, :invalid}

  defp sequence_given(nil), do: {:ok, nil}
  defp sequence_given(sequence) when is_integer(sequence) and sequence > 0, do: {:ok, sequence}
  defp sequence_given(_other), do: {:error, :invalid}

  # The id of the message the caller saw at that sequence: the console sends it, so a stream made
  # again since the page was read cannot put another message under the person's choice.
  defp parked_id_given(nil, _sequence), do: {:ok, nil}

  defp parked_id_given(id, sequence)
       when is_binary(id) and id != "" and byte_size(id) <= 512 and sequence != nil,
       do: {:ok, id}

  defp parked_id_given(_other, _sequence), do: {:error, :invalid}

  defp wanted(action, consumer, sequence, parked_id),
    do: %{
      action: String.to_existing_atom(action),
      consumer: consumer,
      sequence: sequence,
      parked_id: parked_id,
      parked_at: nil
    }

  # #2130: a sequence names a copy only while its stream lives; a stream made again counts from 1.
  # The request carries the id and the time of parking of the copy listed, and the operator acts
  # on no other. An id the caller gave must be the listed copy's.
  defp copy_named(_status, %{sequence: nil} = request), do: {:ok, request}

  defp copy_named(status, %{sequence: sequence, consumer: consumer} = request) do
    status.parked.messages
    |> Enum.find(&(&1.sequence == sequence and &1.consumer == consumer))
    |> named(request)
  end

  # A copy the status names without when it was parked could not be told from another.
  defp named(%{parked_at: %DateTime{} = parked_at} = listed, %{parked_id: wanted} = request)
       when wanted == nil or wanted == listed.id,
       do: {:ok, %{request | parked_id: listed.id || "", parked_at: parked_at}}

  defp named(_listed_or_none, _request), do: {:error, :not_found}

  # The object holds a bounded number of requests the operator has not done: the requests decided
  # and not taken yet, with those it held when its status was read, stay within it, under a lock.
  # A request taken meanwhile is not counted; the cluster's side writes no more than the object
  # holds, and keeps the rest for a later write (`Ehos.Environments.Cluster.request_parked/2`).
  # The environment's row is shared, as every decision that makes something name it does, so a
  # removal waits for the request or the request sees the removal (D-58).
  defp room(environment, status) do
    _locked = Locks.locked("parked-requests:" <> environment.id)
    # One decided more than an hour before is never written: it takes no room.
    decided =
      environment.id
      |> of_environment()
      |> where(^dynamic([r], not (^expired_condition())))
      |> Repo.aggregate(:count)

    cond do
      Environments.lock_current(environment.id, :share) == nil -> {:error, :not_found}
      decided + length(status.parked.requested) < @requests -> :ok
      true -> {:error, :too_many_waiting}
    end
  end

  defp of_environment(id),
    do: from(r in ParkedRequest, where: r.environment_id == ^id, order_by: [r.inserted_at, r.id])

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
  # not take stays for `write_pending/0`. The environment's requests not taken yet go with it, in
  # their order, so that the operator does them in the order they were decided.
  @doc """
  Drops the requests in the environment `environment_id` that the cluster has not taken, in the
  decision that removes it: nothing is left for them to act on. Returns how many.
  """
  @spec dropped(Ecto.UUID.t()) :: non_neg_integer()
  def dropped(environment_id) do
    {count, _} =
      Repo.delete_all(from r in ParkedRequest, where: r.environment_id == ^environment_id)

    count
  end

  defp written({:ok, request}, environment) do
    # One decided more than an hour before waits for the poller, which drops it.
    rows = environment.id |> of_environment() |> where(^dynamic([r], not (^expired_condition())))
    _taken = taken(environment, Repo.all(rows))
    # #2375: the console's pages show the request at their next read, through the API too.
    :ok = Environments.forget_shown_status(environment.name)
    {:ok, request}
  end

  defp written(refused, _environment), do: refused

  defp taken(_environment, []), do: 0

  defp taken(%Environment{name: name} = environment, rows) do
    requests =
      Enum.map(rows, &Map.take(&1, [:id, :action, :consumer, :sequence, :parked_id, :parked_at]))

    case Cluster.current().request_parked(environment, requests) do
      {:ok, taken} ->
        rows |> Enum.filter(&(&1.id in taken)) |> forgotten()

      {:error, :not_found} ->
        Logger.warning(
          "#{length(rows)} requests about parked messages in #{name} are dropped: " <>
            "the environment's object is gone, or is another environment's of that name"
        )

        forgotten(rows)

      {:error, reason} ->
        Logger.warning(
          "#{length(rows)} requests about parked messages in #{name} are on the next pass: " <>
            Ehos.Cluster.describe(reason)
        )

        0
    end
  end

  defp forgotten(rows) do
    ids = Enum.map(rows, & &1.id)
    {deleted, _} = Repo.delete_all(from r in ParkedRequest, where: r.id in ^ids)
    deleted
  end
end
