defmodule Ehos.Telemetry do
  @moduledoc """
  Reading the logs EHOS keeps (D-93, D-94, #464): an application's in one environment, or EHOS's
  own. The console's Logs view and `/api/v1`'s logs call the same functions, so both read the same
  lines and are refused alike (P-4).

  A reading needs `ehos.telemetry.read` at the application × environment it reads, or at the whole
  platform for EHOS's own. The store is asked only for the tenant and the stream fields of the
  scope just checked (`Ehos.Telemetry.Store`); what a person sends goes into the query alone,
  which those bound.

  Every reading is recorded as `telemetry.read`: a refusal, and an accepted reading with its scope
  and filters, never a line. A name that is none is told only to someone who could read whatever
  it would have named, as a deployment's history is.
  """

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
  alias Ehos.Telemetry.{Query, Store}

  @capability "ehos.telemetry.read"

  # D-93: EHOS's own lines are its application, as the collector names them.
  @platform_stream %{"ehos.application" => "ehos"}

  @typedoc "Whose logs: an application's in an environment, by their names, or EHOS's own."
  @type target :: {String.t(), String.t()} | :platform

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
  The lines of `target` that `params` asks for, read as `scope`.

  `params` are the console's and the API's, with string keys: `"deployment"` (an application's
  deployment, read as its image), `"since"`, `"grep"`, `"limit"` and `"after"`, each optional
  (`Ehos.Telemetry.Query`). A store that does not answer, or none, is `:unavailable`.
  """
  @spec read(Scope.t() | nil, target(), map()) :: {:ok, page()} | {:error, refusal()}
  def read(scope, {name, environment_name}, params)
      when is_binary(name) and is_binary(environment_name) and is_map(params) do
    given = %{"application" => Audit.given(name), "environment" => Audit.given(environment_name)}

    case {Applications.get_application_by_name(name),
          Environments.get_environment_by_name(environment_name)} do
      {%Application{} = application, %Environment{} = environment} ->
        at = {:application, application.id, environment.id}

        with :ok <- may_read(scope, at, given),
             {:ok, query} <-
               checked(scope, at, given, application_query(application, environment, params)) do
          stream = %{
            "ehos.application" => application.name,
            "ehos.environment" => environment.name
          }

          run(scope, at, given, :applications, stream, query)
        end

      {application, _none} ->
        unknown(scope, application, given)
    end
  end

  def read(scope, :platform, params) when is_map(params) do
    with :ok <- may_read(scope, :platform, %{}),
         {:ok, query} <- checked(scope, :platform, %{}, platform_query(params)) do
      run(scope, :platform, %{}, :platform, @platform_stream, query)
    end
  end

  @doc "Whether `scope` may read the logs of `application` in `environment`."
  @spec readable?(Scope.t() | nil, Application.t(), Environment.t()) :: boolean()
  def readable?(scope, %Application{id: id}, %Environment{id: environment_id}),
    do: Authority.allowed?(principal(scope), @capability, {:application, id, environment_id})

  @doc "Whether `scope` may read EHOS's own logs."
  @spec platform_readable?(Scope.t() | nil) :: boolean()
  def platform_readable?(scope), do: Authority.allowed?(principal(scope), @capability, :platform)

  defp may_read(scope, at, given) do
    if Authority.allowed?(principal(scope), @capability, at) do
      :ok
    else
      _ = refuse(scope, :missing_capability, at, given)
      {:error, :forbidden}
    end
  end

  # Filters that are not a reading's are refused, and recorded with what was wrong (FM-21).
  defp checked(_scope, _at, _given, {:ok, query}), do: {:ok, query}

  defp checked(scope, at, given, {:error, {:invalid, reasons}} = refused) do
    _ = refuse(scope, reasons, at, given)
    refused
  end

  # A name that is none: told to someone who could read whatever it named, and otherwise refused,
  # for the application when it is one, or with the names alone.
  defp unknown(scope, application, given) do
    at = if application, do: {:application, application.id}, else: :platform

    if Enum.any?(Authority.scopes(principal(scope), @capability), &Authority.contains?(&1, at)) do
      {:error, :not_found}
    else
      _ = refuse(scope, :missing_capability, at, given)
      {:error, :forbidden}
    end
  end

  defp application_query(application, environment, params) do
    with {:ok, query} <- Query.parse(params),
         {:ok, image} <- image(application, environment, Map.get(params, "deployment")) do
      {:ok, %{query | image: image}}
    end
  end

  defp platform_query(params) do
    if Map.get(params, "deployment") in [nil, ""],
      do: Query.parse(params),
      else: {:error, {:invalid, ["deployment names an application's deployment, not EHOS's"]}}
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

  defp run(scope, at, given, tenant, stream, query) do
    details = Map.merge(given, filters(query))

    case Store.query(tenant, stream, Query.logsql(query)) do
      # One line past the bound: nothing to show, nor to go on from. Saying there are no lines
      # would hide every older one.
      {:ok, [], :cut} ->
        _ = refuse(scope, :too_large, at, details)
        {:error, :too_large}

      {:ok, lines, read} ->
        {lines, next} = page(lines, query.limit, read)

        _ =
          Audit.allowed!(scope, "telemetry.read",
            capability: @capability,
            scope: at,
            details: Map.put(details, "lines", length(lines))
          )

        {:ok, %{lines: lines, since: query.since, next: next && Query.encode_cursor(next)}}

      {:error, reason} ->
        _ = refuse(scope, refusal_reason(reason), at, details)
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

  defp refuse(scope, reason, at, details),
    do:
      Audit.refused(scope, "telemetry.read", reason,
        capability: @capability,
        scope: at,
        details: details
      )

  defp principal(scope), do: scope && scope.person
end
