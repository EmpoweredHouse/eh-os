defmodule Ehos.Environments.Cluster do
  @moduledoc """
  The governance plane's side of an environment in the cluster: it writes the `EhosEnvironment`
  object and reads back the status the operator wrote (D-55). It writes EHOS objects in
  `ehos-system` and nothing else, which is all its `Role` allows.

  A behaviour, so the console and its tests do not need a cluster (`Ehos.Environments.ClusterMock`
  in tests). The implementation is `Ehos.Environments.ClusterImpl`, chosen at compile time with
  `config :ehos, Ehos.Environments.Cluster, impl: …` (D-160). Every call answers within
  `timeout/0`: they are made while a person waits, inside a decision's transaction.
  """

  alias Ehos.Cluster.Client
  alias Ehos.Environments.{Environment, Settings}

  @typedoc "What the operator reported about an environment."
  @type status :: %{
          type: String.t() | nil,
          ready: boolean() | :unknown,
          reason: String.t() | nil,
          message: String.t() | nil,
          clamped: String.t() | nil,
          deleting: boolean(),
          delivery: [delivery()],
          parked: parked()
        }

  @typedoc """
  What is parked in the environment (D-216): how many messages, and of each application (nil
  when the operator did not say), whether their stream is full, how many parked messages the
  operator never saw, the oldest messages of each durable consumer (100 in all), those it could
  not park, and the requests of people the operator has not done yet.
  """
  @type parked :: %{
          count: non_neg_integer(),
          counts: %{String.t() => non_neg_integer()} | nil,
          full: boolean(),
          unseen: non_neg_integer(),
          messages: [parked_message()],
          lost: [parked_message()],
          requested: [requested()]
        }

  @typedoc """
  A request the operator has not done yet, with why it waits when the operator's last pass said
  (D-218): its copy does not fit the room of its publisher's stream, or NATS takes it no more.
  `waiting_sequence` names the copy that stops it, when one copy alone does.
  """
  @type requested :: %{
          id: String.t(),
          action: :deliver | :drop,
          consumer: String.t(),
          sequence: pos_integer() | nil,
          parked_id: String.t() | nil,
          parked_at: DateTime.t() | nil,
          waiting: String.t() | nil,
          waiting_sequence: pos_integer() | nil
        }

  @typedoc """
  A parked message, or one lost before it was parked: its sequence among the parked messages
  (nil for a lost one), the durable consumer that did not take it and that consumer's
  application, event and engine consumer; its id, when it was published and parked, how often it
  was delivered, and the reason the transport gave, if any.
  """
  @type parked_message :: %{
          sequence: pos_integer() | nil,
          consumer: String.t(),
          application: String.t(),
          event: String.t(),
          engine_consumer: String.t(),
          id: String.t() | nil,
          published_at: DateTime.t() | nil,
          parked_at: DateTime.t() | nil,
          deliveries: non_neg_integer() | nil,
          reason: String.t() | nil
        }

  @typedoc """
  A person's request to deliver again (`:deliver`) or drop (`:drop`) one parked message, by its
  sequence, or every one of a durable consumer (`sequence: nil`). A request for one message names
  the copy it was made for, by the id and the time of parking the status listed (`parked_id`,
  `parked_at`), so that the operator acts on no other copy at that sequence.
  """
  @type request :: %{
          id: String.t(),
          action: :deliver | :drop,
          consumer: String.t(),
          sequence: pos_integer() | nil,
          parked_id: String.t() | nil,
          parked_at: DateTime.t() | nil
        }

  @typedoc """
  How one durable consumer for events takes its messages, as the operator read it (D-206): its
  NATS name, the application that takes the event, through which engine consumer; how many messages wait, wait
  for an acknowledgement and were delivered again; since when the oldest message not acknowledged
  waits, when its stream dropped one it had not acknowledged, and its problems, the gravest first.
  """
  @type delivery :: %{
          consumer: String.t() | nil,
          application: String.t(),
          event: String.t(),
          engine_consumer: String.t(),
          waiting: non_neg_integer(),
          unacknowledged: non_neg_integer(),
          redelivered: non_neg_integer(),
          since: DateTime.t() | nil,
          missed_at: DateTime.t() | nil,
          problems: [problem()]
        }

  @typedoc """
  A problem of a durable consumer: its stream dropped a message it had not acknowledged
  (`:missed`), it delivers nothing more until a message is acknowledged (`:blocked`), its stream
  drops one soon (`:at_risk`), or nothing was acknowledged for 5 minutes while messages waited
  (`:stuck`).
  """
  @type problem :: :missed | :blocked | :at_risk | :stuck

  @problems %{
    "missed" => :missed,
    "blocked" => :blocked,
    "atRisk" => :at_risk,
    "stuck" => :stuck
  }

  @doc "Writes the environment's object, creating it or making it equal to `environment`."
  @callback apply_environment(Environment.t()) :: :ok | {:error, Ehos.Cluster.error()}

  @doc "Deletes the environment's object. One that is already gone is `:ok`."
  @callback delete_environment(name :: String.t()) :: :ok | {:error, Ehos.Cluster.error()}

  @doc """
  The status of the environment's object, or `{:error, :not_found}` when there is no such object.
  An object being deleted still exists, with `deleting: true`.
  """
  @callback environment_status(name :: String.t()) ::
              {:ok, status()} | {:error, Ehos.Cluster.error()}

  @doc """
  The status of every environment's object, by name, without how its durable consumers take their
  messages and what is parked there (`delivery` empty, `parked` with nothing): those are many,
  and only `c:environment_status/1` reads them (#2113).
  """
  @callback environment_statuses() ::
              {:ok, %{optional(String.t()) => status()}} | {:error, Ehos.Cluster.error()}

  @doc """
  Adds `requests`, in their order, to the requests on `environment`'s object that the operator
  has not done yet (D-216), as a writer of its own, so that writing the environment again leaves
  them. A request there already keeps its place, and one the operator did already is left out.
  The object holds at most 100 requests the operator has not done: those past them are not
  written. Answers the ids of `requests` that the object holds now or the operator did, or
  `{:error, :not_found}` when no object of the environment's name is there, or the one there is
  another environment's of that name (#2172).
  """
  @callback request_parked(environment :: Environment.t(), [request()]) ::
              {:ok, [String.t()]} | {:error, Ehos.Cluster.error()}

  @doc "How long a call may take, in milliseconds."
  @spec timeout() :: pos_integer()
  def timeout, do: 5_000

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc """
  The annotation on an environment's object that names the environment it was written for, by its
  id (#2172): an object of a new environment of a removed one's name is not the removed one's.
  """
  @spec environment_id_annotation() :: String.t()
  def environment_id_annotation, do: "#{Ehos.Cluster.group()}/environment-id"

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module

  @doc """
  The governance plane's connection to the Kubernetes API, as `Ehos.Environments.Settings` names
  it, for every client of its own: environments,
  deployments and the installation's reading. Built for each call: from a service account it reads
  the token the kubelet renews.
  """
  @spec conn() :: {:ok, K8s.Conn.t()} | {:error, :not_configured | String.t()}
  def conn do
    case Settings.current().cluster_conn() do
      nil -> {:error, :not_configured}
      connection -> Client.current().connect(connection)
    end
  end

  @doc """
  The status an `EhosEnvironment` object carries, read from its `Ready` condition (D-28). No
  condition yet is `:unknown`. `clamped` is what the operator said it held to the installation's
  ceiling, from its `QuotaClamped` condition, or nil when it held nothing (D-143). `delivery` is
  how each durable consumer for events takes its messages, from `eventsDelivery`.
  """
  @spec status(map()) :: status()
  def status(object) do
    conditions = object |> get_in(["status", "conditions"]) |> List.wrap()
    ready = Enum.find(conditions, &(is_map(&1) and &1["type"] == "Ready"))
    clamped = Enum.find(conditions, &(is_map(&1) and &1["type"] == "QuotaClamped"))

    %{
      type: get_in(object, ["spec", "type"]),
      ready: ready(ready),
      reason: ready && ready["reason"],
      message: ready && ready["message"],
      clamped: clamped(clamped),
      deleting: is_map_key(object["metadata"] || %{}, "deletionTimestamp"),
      delivery:
        object
        |> get_in(["status", "eventsDelivery"])
        |> List.wrap()
        |> Enum.filter(&is_map/1)
        |> Enum.map(&delivery/1),
      parked: parked(object)
    }
  end

  @doc """
  The requests on `object`, an `EhosEnvironment`, that the operator has not done yet, as its
  spec holds them (D-216).
  """
  @spec pending(map()) :: [map()]
  def pending(object) do
    object
    |> get_in(["spec", "eventsParkedRequests"])
    |> List.wrap()
    |> Enum.filter(&(is_map(&1) and not handled?(object, &1["id"])))
  end

  @doc """
  Whether the operator reported the request `id` done on `object`, an `EhosEnvironment` (D-216).
  """
  @spec handled?(map(), String.t()) :: boolean()
  def handled?(object, id),
    do: id in List.wrap(get_in(object, ["status", "eventsParked", "handled"]))

  # #2289: how many messages the consumers of each application have parked; nil from an operator
  # that does not say.
  defp counts(nil), do: nil

  defp counts(counts),
    do:
      for(
        %{"application" => application, "count" => count} <- List.wrap(counts),
        is_binary(application) and is_integer(count),
        into: %{},
        do: {application, count}
      )

  defp parked(object) do
    parked = get_in(object, ["status", "eventsParked"]) || %{}

    waiting =
      for %{"id" => id} = entry <- List.wrap(parked["waiting"]),
          into: %{},
          do: {id, entry}

    %{
      count: parked["count"] || 0,
      counts: counts(parked["counts"]),
      full: parked["full"] == true,
      unseen: parked["unseen"] || 0,
      messages: parked |> Map.get("messages") |> List.wrap() |> Enum.map(&parked_message/1),
      lost: parked |> Map.get("lost") |> List.wrap() |> Enum.map(&parked_message/1),
      requested:
        object
        |> pending()
        |> Enum.map(fn request ->
          %{
            id: request["id"],
            action: if(request["action"] == "drop", do: :drop, else: :deliver),
            consumer: request["consumer"],
            sequence: request["sequence"],
            parked_id: request["parkedId"],
            parked_at: time(request["parkedAt"]),
            waiting: get_in(waiting, [request["id"], "reason"]),
            waiting_sequence: get_in(waiting, [request["id"], "sequence"])
          }
        end)
    }
  end

  defp parked_message(entry) do
    %{
      sequence: entry["sequence"],
      consumer: entry["consumer"],
      application: entry["application"],
      event: entry["event"],
      engine_consumer: entry["engineConsumer"],
      id: entry["id"],
      published_at: time(entry["publishedAt"]),
      parked_at: time(entry["parkedAt"] || entry["at"]),
      deliveries: entry["deliveries"],
      reason: entry["reason"]
    }
  end

  defp delivery(record) do
    %{
      consumer: record["consumer"],
      application: record["application"],
      event: record["event"],
      engine_consumer: record["engineConsumer"],
      waiting: record["waiting"] || 0,
      unacknowledged: record["unacknowledged"] || 0,
      redelivered: record["redelivered"] || 0,
      since: time(record["since"]),
      missed_at: time(record["missedAt"]),
      problems:
        for(problem <- List.wrap(record["problems"]), known = @problems[problem], do: known)
    }
  end

  defp time(at) when is_binary(at) do
    case DateTime.from_iso8601(at) do
      {:ok, time, _offset} -> time
      {:error, _reason} -> nil
    end
  end

  defp time(_none), do: nil

  defp clamped(%{"status" => "True", "message" => message}) when is_binary(message), do: message
  defp clamped(_none), do: nil

  defp ready(%{"status" => "True"}), do: true
  defp ready(%{"status" => "False"}), do: false
  defp ready(_none), do: :unknown
end

defmodule Ehos.Environments.ClusterImpl do
  @moduledoc """
  `Ehos.Environments.Cluster` through the Kubernetes API, as the governance plane's own service
  account in the cluster, or a kubeconfig context in development: `config :ehos,
  Ehos.Environments.Cluster, conn: …`, as `c:Ehos.Cluster.Client.connect/1` takes it.
  """

  @behaviour Ehos.Environments.Cluster

  alias Ehos.Cluster.Client
  alias Ehos.Environments.Cluster
  alias Ehos.Environments.Environment

  @api_version "#{Ehos.Cluster.group()}/v1alpha1"
  @kind "EhosEnvironment"
  @field_manager "ehos-governance"
  # D-216: the requests about parked messages have a writer of their own, so that writing the
  # environment, which owns the rest of its spec, leaves them.
  @requests_manager "ehos-governance-parked"
  # The most requests the object holds that the operator has not done, as its schema's maxItems.
  @requests 100

  @impl true
  def apply_environment(%Environment{name: name, type: type} = environment) do
    metadata =
      %{"name" => name, "namespace" => Ehos.Cluster.namespace()}
      |> maybe_put(
        "annotations",
        environment.id && %{Cluster.environment_id_annotation() => environment.id}
      )

    object = %{
      "apiVersion" => @api_version,
      "kind" => @kind,
      "metadata" => metadata,
      "spec" => spec(Atom.to_string(type), environment)
    }

    object
    |> K8s.Client.apply(field_manager: @field_manager, force: true)
    |> run()
  end

  # D-98: an ephemeral environment's quota and limits, which the operator applies.
  defp spec("ephemeral", %Environment{quota: quota, limits: limits}) when is_map(quota),
    do: %{"type" => "ephemeral", "quota" => quota, "limits" => limits || []}

  # D-143: any other's own, which the operator merges over the chart's; only what it names, so a
  # server-side apply drops what a clearing took away.
  defp spec("production", %Environment{quota: quota, limits: limits}) do
    %{"type" => "production"}
    |> then(&if(is_map(quota), do: Map.put(&1, "quota", quota), else: &1))
    |> then(&if(is_list(limits), do: Map.put(&1, "limits", limits), else: &1))
  end

  defp spec(type, _environment), do: %{"type" => type}

  @impl true
  def request_parked(%Environment{} = environment, requests) do
    deadline = System.monotonic_time(:millisecond) + Cluster.timeout()
    request_parked(environment, requests, {3, deadline})
  end

  # The requests are written whole, so each write names the version it read: a request written
  # meanwhile makes it a conflict, and it is read and written again. Each read, write and try
  # takes what is left of one `timeout/0`. A request is written once more when the cluster's answer
  # to a write was lost (#2129): one there already keeps its place, so the operator does the
  # requests in the order they were decided, and one the operator did already is not written again,
  # since the operator lists only the last requests it did and could do it twice.
  #
  # #2172: an object that names another environment by its id is not this one's, which is gone; an
  # object written before objects named theirs is taken as this one's.
  defp request_parked(
         %Environment{name: name} = environment,
         requests,
         {_tries, deadline} = budget
       ) do
    with {:ok, left} <- left(deadline),
         {:ok, object} <- @api_version |> K8s.Client.get(@kind, path(name)) |> read(left),
         :ok <- of_environment(object, environment),
         {:ok, left} <- left(deadline) do
      pending = Cluster.pending(object)
      ids = MapSet.new(pending, & &1["id"])
      {held, new} = Enum.split_with(requests, &(Cluster.handled?(object, &1.id) or &1.id in ids))
      new = Enum.take(new, max(@requests - length(pending), 0))
      taken = Enum.map(held ++ new, & &1.id)

      if new == [],
        do: {:ok, taken},
        else:
          object
          |> requests_applied(name, pending ++ Enum.map(new, &wire/1))
          |> run(left)
          |> requested_again(environment, requests, budget)
          |> taken(taken)
    end
  end

  defp taken(:ok, ids), do: {:ok, ids}
  defp taken(error, _ids), do: error

  defp requests_applied(object, name, requests) do
    K8s.Client.apply(
      %{
        "apiVersion" => @api_version,
        "kind" => @kind,
        "metadata" => %{
          "name" => name,
          "namespace" => Ehos.Cluster.namespace(),
          "resourceVersion" => get_in(object, ["metadata", "resourceVersion"])
        },
        "spec" => %{"eventsParkedRequests" => requests}
      },
      field_manager: @requests_manager,
      force: true
    )
  end

  defp requested_again({:error, :conflict}, environment, requests, {tries, deadline})
       when tries > 1,
       do: request_parked(environment, requests, {tries - 1, deadline})

  defp requested_again(result, _name, _requests, _budget), do: result

  defp of_environment(object, %Environment{id: id}) do
    case get_in(object, ["metadata", "annotations", Cluster.environment_id_annotation()]) do
      nil -> :ok
      ^id -> :ok
      _another -> {:error, :not_found}
    end
  end

  defp left(deadline) do
    case deadline - System.monotonic_time(:millisecond) do
      left when left > 0 -> {:ok, left}
      _none -> {:error, :timeout}
    end
  end

  defp wire(request) do
    %{
      "id" => request.id,
      "action" => Atom.to_string(request.action),
      "consumer" => request.consumer
    }
    |> maybe_put("sequence", request.sequence)
    |> maybe_put("parkedId", request.parked_id)
    |> maybe_put("parkedAt", request.parked_at && DateTime.to_iso8601(request.parked_at))
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  @impl true
  def delete_environment(name) do
    case @api_version |> K8s.Client.delete(@kind, path(name)) |> run() do
      {:error, :not_found} -> :ok
      result -> result
    end
  end

  @impl true
  def environment_status(name) do
    with {:ok, object} <- @api_version |> K8s.Client.get(@kind, path(name)) |> read() do
      {:ok, Cluster.status(object)}
    end
  end

  @impl true
  def environment_statuses do
    operation = K8s.Client.list(@api_version, @kind, namespace: Ehos.Cluster.namespace())

    with {:ok, items} <- operation |> read() |> Ehos.Cluster.items() do
      {:ok, Map.new(items, &{&1["metadata"]["name"], &1 |> without_events() |> Cluster.status()})}
    end
  end

  # The requests about parked messages too: with no `handled` beside them, each would read as
  # waiting.
  defp without_events(object) do
    object
    |> drop_in("status", ["eventsDelivery", "eventsParked"])
    |> drop_in("spec", ["eventsParkedRequests"])
  end

  defp drop_in(object, key, keys) do
    case object do
      %{^key => %{} = part} -> %{object | key => Map.drop(part, keys)}
      _other -> object
    end
  end

  defp path(name), do: [namespace: Ehos.Cluster.namespace(), name: name]

  defp run(operation, timeout \\ Cluster.timeout()) do
    with {:ok, conn} <- Cluster.conn() do
      Client.current().run(conn, operation, timeout)
    end
  end

  defp read(operation, timeout \\ Cluster.timeout()) do
    with {:ok, conn} <- Cluster.conn() do
      Client.current().read(conn, operation, timeout)
    end
  end
end
