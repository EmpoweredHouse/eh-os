defmodule Ehos.Telemetry do
  @moduledoc """
  Reads the logs EHOS keeps (D-93, D-94): an application's in one environment, EHOS's own, or the
  security lines (D-244): the ingress controller's access log, the cluster's own components, the
  server's own lines for SSH, sudo and k3s (D-245), and the API server's audit log (D-264).
  The console's Logs view and `/api/v1`'s logs call the same functions, so both read the same
  lines and are refused alike (P-4).

  A reading needs `ehos.telemetry.read` at the application × environment it reads,
  `ehos.platform_telemetry.read` at the whole platform for EHOS's own, or
  `ehos.security_telemetry.read` there for the security lines: reading an application's logs is
  never a side effect of running the platform, and an access line's path can hold an
  application's token. The store is asked only for
  the tenant and the stream fields of the scope just checked (`Ehos.Telemetry.Store`); what a
  person sends goes into the query alone, which those bound.

  Every reading is recorded as `telemetry.read`: a refusal, and an accepted reading with its scope
  and filters, never a line. A name that is none is told only to someone who could read whatever
  it would have named, as a deployment's history is.

  EHOS itself, for no person, counts the connections the ingress controller refused, and asks which
  address it refused most (`connections_refused/2`, `most_refused/2`, D-263): never a line, and with
  no record.
  """

  use Boundary,
    deps: [
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Clock,
      Ehos.Deployments,
      Ehos.Environments,
      Ehos.Repo
    ]

  import Ecto.Query, only: [from: 2]

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Repo
  alias Ehos.Telemetry.{Follower, Query, Settings, Store}

  @capability "ehos.telemetry.read"
  @platform_capability "ehos.platform_telemetry.read"
  # D-244: an access line's path can hold the token of an application's link, so the platform
  # operator, who reads EHOS's own logs and no application's data (D-102), does not read these.
  @security_capability "ehos.security_telemetry.read"

  # D-93: EHOS's own lines are its application, as the collector names them.
  @platform_stream %{"ehos.application" => "ehos"}
  # D-244: the security lines, as the collector marks them in their own tenant.
  @security_stream %{"ehos.source" => "security"}

  @typedoc """
  Whose logs: an application's in an environment, by their names, EHOS's own, or the security
  lines.
  """
  @type target :: {String.t(), String.t()} | :platform | :security

  @typedoc """
  A page of lines, newest first, each a map of its fields as the store keeps them (`_time`,
  `_msg`, the attributes the collector set); the earliest time it reads, which a next page reads
  again; and the cursor of the next page, if there is one.
  """
  @type page :: %{lines: [map()], since: DateTime.t(), next: String.t() | nil}

  @typedoc "Why a reading was refused."
  @type refusal ::
          :forbidden | :not_found | :unavailable | :too_large | {:invalid, [String.t()]}

  @doc """
  The configuration `config/runtime.exs` gives this module from the environment `env`
  (`System.get_env/0`'s map), read through `Ehos.Telemetry.Settings`: `store:`, the log store the
  chart runs (#464), from `EHOS_TELEMETRY_STORE_URL` and `EHOS_TELEMETRY_STORE_PASSWORD_FILE`,
  which it needs with it; `nil` without the address, and a reading then says the logs are
  unavailable. A tail's timings and the heartbeat are no setting: `Ehos.Telemetry.SettingsImpl`
  holds them, and only a test changes them (D-160).

  Raises `ArgumentError` when the address is given without the password's file.

      iex> Ehos.Telemetry.from_env!(%{})
      [store: nil]
  """
  @spec from_env!(%{optional(String.t()) => String.t()}) :: [store: Settings.store() | nil]
  def from_env!(env) do
    [store: store!(env["EHOS_TELEMETRY_STORE_URL"], env["EHOS_TELEMETRY_STORE_PASSWORD_FILE"])]
  end

  @doc "How often, in milliseconds, the API's tail sends a heartbeat while no line comes."
  @spec heartbeat() :: pos_integer()
  def heartbeat, do: Settings.current().heartbeat()

  defp store!(nil, _password_file), do: nil

  defp store!(_url, nil),
    do:
      raise(
        ArgumentError,
        "EHOS_TELEMETRY_STORE_PASSWORD_FILE is required when EHOS_TELEMETRY_STORE_URL is set"
      )

  defp store!(url, password_file), do: %{url: url, password_file: password_file}

  @doc """
  The lines of `target` that `params` asks for, read as `scope`.

  `params` are the console's and the API's, with string keys: `"deployment"` (an application's
  deployment, read as its image), `"since"`, `"grep"`, `"limit"` and `"after"`, each optional
  (`Ehos.Telemetry.Query`). A store that does not answer, or none, is `:unavailable`.
  """
  @spec read(Scope.t() | nil, target(), map()) :: {:ok, page()} | {:error, refusal()}
  def read(scope, target, params) do
    with {:ok, reading} <- prepare(scope, target, params), do: run(scope, reading)
  end

  @doc """
  Follows the lines of `target` as they come, for `scope` (D-97): `params` as `read/3` takes them,
  of which only `"deployment"` and `"grep"` narrow a tail. The lines go to `:subscriber`, the
  caller unless it says otherwise, as `Ehos.Telemetry.Follower` says, from `:start_offset`
  seconds back, at most five minutes. `:ends_at`, a Unix time, ends it sooner than its hour: the
  API's tail ends with the credential that opened it.

  A principal follows at most three tails at once; a fourth is `:too_many_tails`. A tail is one
  `telemetry.read` record, with `"follow"` in its details.
  """
  @spec follow(Scope.t() | nil, target(), map(), keyword()) ::
          {:ok, pid()} | {:error, refusal() | :too_many_tails}
  def follow(scope, target, params, opts \\ []) do
    with {:ok, reading} <- prepare(scope, target, params), do: start(scope, reading, opts)
  end

  @doc "A line's time to the nanosecond, so two compare as strings (`Ehos.Telemetry.Query`)."
  @spec nanoseconds(String.t()) :: String.t()
  defdelegate nanoseconds(time), to: Query

  @doc "Whether `time` is a line's time as the store writes it (`Ehos.Telemetry.Query`)."
  @spec store_time?(term()) :: boolean()
  defdelegate store_time?(time), to: Query

  @doc """
  Ends a tail `follow/4` started, once its follower has handled what already waits for it: lines,
  its end, or a check that records a refusal may still come, and the subscriber ignores a tail it
  let go of. It counts toward its principal's three until the Registry lets go of it, shortly
  after it has gone.
  """
  @spec unfollow(pid()) :: :ok
  def unfollow(follower), do: Follower.stop(follower)

  # Whose lines, checked: the scope, what the caller gave, the tenant and the stream fields the
  # store is narrowed to, and the filters.
  defp prepare(scope, {name, environment_name}, params)
       when is_binary(name) and is_binary(environment_name) and is_map(params) do
    given = %{"application" => Audit.given(name), "environment" => Audit.given(environment_name)}

    application = Applications.get_application_by_name(name)

    # D-98, #654: another application's ephemeral environment is none of this one's.
    environment =
      with %Application{} <- application,
           %Environment{} = environment <- Environments.get_environment_by_name(environment_name),
           true <- Environments.of_application?(environment, application.id),
           do: environment,
           else: (_none -> nil)

    case {application, environment} do
      {%Application{} = application, %Environment{} = environment} ->
        application_prepared(scope, {application, environment}, given, params)

      {application, _none} ->
        unknown(scope, application, given)
    end
  end

  defp prepare(scope, :platform, params) when is_map(params) do
    with :ok <- may_read(scope, :platform, %{}, @platform_capability),
         {:ok, query} <-
           checked(scope, :platform, %{}, @platform_capability, platform_query(params, "EHOS's")) do
      {:ok,
       %{
         at: :platform,
         capability: @platform_capability,
         given: %{},
         tenant: :platform,
         stream: @platform_stream,
         query: query
       }}
    end
  end

  # D-244: read with a right of its own, at the whole platform, and recorded with the source.
  defp prepare(scope, :security, params) when is_map(params) do
    given = %{"source" => "security"}

    with :ok <- may_read(scope, :platform, given, @security_capability),
         {:ok, query} <-
           checked(scope, :platform, given, @security_capability, platform_query(params, nil)) do
      {:ok,
       %{
         at: :platform,
         capability: @security_capability,
         given: given,
         tenant: :security,
         stream: @security_stream,
         query: query
       }}
    end
  end

  defp application_prepared(scope, {application, environment}, given, params) do
    at = {:application, application.id, environment.id}

    with :ok <- may_read(scope, at, given, @capability),
         {:ok, query} <-
           checked(
             scope,
             at,
             given,
             @capability,
             application_query(application, environment, params)
           ) do
      stream = %{
        "ehos.application" => application.name,
        "ehos.environment" => environment.name
      }

      {:ok,
       %{
         at: at,
         capability: @capability,
         given: given,
         tenant: :applications,
         stream: stream,
         query: query
       }}
    end
  end

  @max_tails 3
  @max_start_offset 300

  defp start(scope, reading, opts) do
    details = follow_details(reading)
    principal = principal(scope)

    spec = %{
      callers: [self() | Process.get(:"$callers", [])],
      subscriber: Keyword.get(opts, :subscriber, self()),
      principal_id: principal.id,
      max_tails: @max_tails,
      tenant: reading.tenant,
      stream: reading.stream,
      logsql: Query.tail_logsql(reading.query),
      start_offset: opts |> Keyword.get(:start_offset, 0) |> min(@max_start_offset) |> max(0),
      ends_at: Keyword.get(opts, :ends_at),
      # Read here, on the caller's process, and given to the follower as it starts.
      timings: Settings.current().timings(),
      # FM-20 for a tail: asked again while it runs, and a refusal is recorded as one.
      still_allowed?: fn -> Authority.allowed?(principal, reading.capability, reading.at) end,
      # Once, when the store has answered or has not, or the binding has gone.
      record: fn
        :allowed ->
          Audit.allowed!(scope, "telemetry.read",
            capability: reading.capability,
            scope: reading.at,
            details: details
          )

        {:refused, reason} ->
          refuse(scope, reason, reading.at, details, reading.capability)
      end
    }

    case DynamicSupervisor.start_child(Ehos.Telemetry.FollowerSupervisor, {Follower, spec}) do
      {:ok, follower} ->
        {:ok, follower}

      {:error, :too_many_tails} ->
        _ = refuse(scope, :too_many_tails, reading.at, details, reading.capability)
        {:error, :too_many_tails}

      # The node's tails are all taken.
      _not_started ->
        _ = refuse(scope, :unavailable, reading.at, details, reading.capability)
        {:error, :unavailable}
    end
  end

  defp follow_details(reading) do
    reading.given
    |> Map.merge(Map.take(filters(reading.query), ["grep", "image"]))
    |> Map.put("follow", true)
  end

  @doc "Whether `scope` may read the logs of `application` in `environment`."
  @spec readable?(Scope.t() | nil, Application.t(), Environment.t()) :: boolean()
  def readable?(scope, %Application{id: id}, %Environment{id: environment_id}),
    do: Authority.allowed?(principal(scope), @capability, {:application, id, environment_id})

  @doc """
  The environments where `scope` may read `application`'s logs, as the console offers them: never
  another application's ephemeral environment (D-98, #647).
  """
  @spec readable_environments(Scope.t() | nil, Application.t()) :: [Environment.t()]
  def readable_environments(scope, %Application{id: id}) do
    held = Authority.scopes(principal(scope), @capability)

    for environment <- Environments.list_environments(),
        Environments.of_application?(environment, id),
        Enum.any?(held, &Authority.contains?(&1, {:application, id, environment.id})),
        do: environment
  end

  @doc """
  The newest deployments of `application` in `environment`, to narrow a reading to one: each its
  id, its image and when it was made. None for someone who may not read its logs there.
  """
  @spec deployments(Scope.t() | nil, Application.t(), Environment.t()) :: [
          %{id: Ecto.UUID.t(), image: String.t(), at: DateTime.t()}
        ]
  def deployments(scope, %Application{} = application, %Environment{} = environment) do
    if readable?(scope, application, environment) do
      Repo.all(
        from d in Deployment,
          where: d.application_id == ^application.id and d.environment_id == ^environment.id,
          order_by: [desc: d.inserted_at, desc: d.id],
          limit: 20,
          select: %{id: d.id, image: d.image, at: d.inserted_at}
      )
    else
      []
    end
  end

  # What Traefik writes for a connection past a bound of D-229 (v3.7.15): a JSON line whose fields a
  # request cannot set, unlike the text of an access line. `test/cluster/alerts_test.exs` fails when
  # a later Traefik writes other words.
  @refused ~s|middlewareType:="InFlightConnTCP" error:"max number of connections reached for"|

  @doc """
  How many connections the ingress controller refused in each minute from `from` to before `to`,
  minutes without one left out. EHOS asks this of the security logs for itself, not for a person
  (D-263): it reads numbers and never a line, so it needs no scope and leaves no audit record.
  """
  @spec connections_refused(DateTime.t(), DateTime.t()) ::
          {:ok, %{DateTime.t() => pos_integer()}} | {:error, :unavailable}
  def connections_refused(from, to) do
    with {:ok, rows} <- refused(from, to, "stats by (_time:1m) count() refused") do
      {:ok,
       for %{"_time" => time, "refused" => count} <- rows, into: %{} do
         {:ok, time, _offset} = DateTime.from_iso8601(time)
         {time, String.to_integer(count)}
       end}
    end
  end

  @doc """
  The address the ingress controller refused most often from `from` to before `to`, with how many
  times, read as `connections_refused/2` does; `nil` when it refused none. `:all` stands for the
  bound of all addresses together, whose refusals name no client.
  """
  @spec most_refused(DateTime.t(), DateTime.t()) ::
          {:ok, {String.t() | :all, pos_integer()} | nil} | {:error, :unavailable}
  def most_refused(from, to) do
    by_address =
      ~s'extract "reached for <address>" from error | stats by (address) count() refused ' <>
        "| sort by (refused desc) | limit 1"

    with {:ok, rows} <- refused(from, to, by_address), do: {:ok, address(rows)}
  end

  defp address([]), do: nil

  defp address([%{"address" => "127.0.0.1", "refused" => count}]),
    do: {:all, String.to_integer(count)}

  # It goes into a mail, so nothing but an address is taken from the line.
  defp address([%{"address" => address, "refused" => count}]) do
    case :inet.parse_strict_address(String.to_charlist(address)) do
      {:ok, address} -> {address |> :inet.ntoa() |> to_string(), String.to_integer(count)}
      {:error, :einval} -> nil
    end
  end

  defp refused(from, to, count) do
    logsql =
      "_time:[#{DateTime.to_iso8601(from)}, #{DateTime.to_iso8601(to)}) #{@refused} | #{count}"

    case Store.current().query(:security, @security_stream, logsql) do
      {:ok, rows, _read} -> {:ok, rows}
      {:error, _reason} -> {:error, :unavailable}
    end
  end

  @doc "Whether `scope` may read EHOS's own logs."
  @spec platform_readable?(Scope.t() | nil) :: boolean()
  def platform_readable?(scope),
    do: Authority.allowed?(principal(scope), @platform_capability, :platform)

  @doc "Whether `scope` may read the security logs (D-244)."
  @spec security_readable?(Scope.t() | nil) :: boolean()
  def security_readable?(scope),
    do: Authority.allowed?(principal(scope), @security_capability, :platform)

  @doc """
  The capability that reads `target`'s logs (D-102): EHOS's own at the whole platform are read
  with one of their own, which reads no application's, and the security lines with another
  (D-244).
  """
  @spec capability(target()) :: Authority.capability()
  def capability(:platform), do: @platform_capability
  def capability(:security), do: @security_capability
  def capability({_application, _environment}), do: @capability

  defp may_read(scope, at, given, capability) do
    if Authority.allowed?(principal(scope), capability, at) do
      :ok
    else
      _ = refuse(scope, :missing_capability, at, given, capability)
      {:error, :forbidden}
    end
  end

  # Filters that are not a reading's are refused, and recorded with what was wrong (FM-21).
  defp checked(_scope, _at, _given, _capability, {:ok, query}), do: {:ok, query}

  defp checked(scope, at, given, capability, {:error, {:invalid, reasons}} = refused) do
    _ = refuse(scope, reasons, at, given, capability)
    refused
  end

  # A name that is none: told to someone who could read whatever it named, and otherwise refused,
  # for the application when it is one, or with the names alone.
  defp unknown(scope, application, given) do
    at = if application, do: {:application, application.id}, else: :platform

    if Enum.any?(Authority.scopes(principal(scope), @capability), &Authority.contains?(&1, at)) do
      {:error, :not_found}
    else
      # An application's name, so the capability it lacked is the application's, wherever `at` is.
      _ = refuse(scope, :missing_capability, at, given, @capability)
      {:error, :forbidden}
    end
  end

  defp application_query(application, environment, params) do
    with {:ok, query} <- Query.parse(params),
         {:ok, image} <- image(application, environment, Map.get(params, "deployment")) do
      {:ok, %{query | image: image}}
    end
  end

  # `whose`, the logs a deployment is not of, where saying so helps.
  defp platform_query(params, whose) do
    cond do
      Map.get(params, "deployment") in [nil, ""] ->
        Query.parse(params)

      whose ->
        {:error, {:invalid, ["deployment names an application's deployment, not #{whose}"]}}

      true ->
        {:error, {:invalid, ["deployment names an application's deployment"]}}
    end
  end

  # D-93's clarification (#454): a deployment's lines are its image's, by the first 32 hex digits
  # of its digest, the label the operator puts on its pods (`Ehos.Operator.Workload`).
  defp image(_application, _environment, none) when none in [nil, ""], do: {:ok, nil}

  defp image(application, environment, id) when is_binary(id) do
    image =
      with {:ok, id} <- Ecto.UUID.cast(id) do
        Repo.one(
          from d in Deployment,
            where:
              d.id == ^id and d.application_id == ^application.id and
                d.environment_id == ^environment.id,
            select: d.image
        )
      end

    case is_binary(image) && Ehos.Cluster.image_label(image) do
      prefix when is_binary(prefix) -> {:ok, prefix}
      _none -> image(application, environment, :none)
    end
  end

  defp image(_application, _environment, _id),
    do: {:error, {:invalid, ["deployment is not one of this environment's deployments"]}}

  defp run(scope, %{
         at: at,
         capability: capability,
         given: given,
         tenant: tenant,
         stream: stream,
         query: query
       }) do
    details = Map.merge(given, filters(query))

    case Store.current().query(tenant, stream, Query.logsql(query)) do
      # One line past the bound: nothing to show, nor to go on from. Saying there are no lines
      # would hide every older one.
      {:ok, [], :cut} ->
        _ = refuse(scope, :too_large, at, details, capability)
        {:error, :too_large}

      {:ok, lines, read} ->
        {lines, next} = page(lines, query.limit, read)

        _ =
          Audit.allowed!(scope, "telemetry.read",
            capability: capability,
            scope: at,
            details: Map.put(details, "lines", length(lines))
          )

        {:ok, %{lines: lines, since: query.since, next: next && Query.encode_cursor(next)}}

      {:error, reason} ->
        _ = refuse(scope, refusal_reason(reason), at, details, capability)
        {:error, reason}
    end
  end

  defp refusal_reason({:invalid, reasons}), do: reasons
  defp refusal_reason(reason), do: reason

  # The store was asked for one line more than the limit: when it came, or the reply was cut at
  # its bound, there is a page after. Lines of one time come in no order, so when the line after
  # the page has the page's last time, or is unknown because the reply was cut, the lines of that
  # time are left to the next page, which reads up to and including it. When the whole page is one
  # time, the next reads before it, and what more there was at that time is not read.
  defp page(lines, limit, read) do
    {shown, more} = Enum.split(lines, limit)
    last = shown != [] && List.last(shown)["_time"]

    cond do
      # A reply cut before its first line ends, one line past the bound, has nothing to go on from.
      shown == [] or (more == [] and read == :whole) -> {shown, nil}
      match?([%{"_time" => ^last} | _], more) or more == [] -> leave_last_time(shown, last)
      true -> {shown, {last, :before}}
    end
  end

  defp leave_last_time(shown, last) do
    case Enum.reject(shown, &(&1["_time"] == last)) do
      [] -> {shown, {last, :before}}
      earlier -> {earlier, {last, :at_or_before}}
    end
  end

  # What a row keeps of a reading: the time range it read, from a duration resolved to a time,
  # the time of the page before, and the filters as given; never a line.
  defp filters(%Query{} = query) do
    %{
      "since" => DateTime.to_iso8601(query.since),
      "after" => query.after && elem(query.after, 0),
      "grep" => query.text && Audit.given(query.text),
      "image" => query.image,
      "limit" => query.limit
    }
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp refuse(scope, reason, at, details, capability),
    do:
      Audit.refused(scope, "telemetry.read", reason,
        capability: capability,
        scope: at,
        details: details
      )

  defp principal(scope), do: scope && scope.person
end
