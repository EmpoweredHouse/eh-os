defmodule Ehos.Operator.ResourceController do
  @moduledoc """
  Realises `EhosResource` objects (D-170): checks each database outside the installation the
  chart lists with a check Job in `ehos-data` (`Ehos.Operator.ResourceCheckJob`), and writes what
  the Job found into the object's status.

  An object is checked only when the operator's own settings list a database of its name, from
  the same values the chart wrote it from, and only while the two agree: the operator never
  checks a database the object alone names. A check runs when the object's generation has none
  yet, and once an hour after the last, or 5 minutes after the last during the first hour it is
  not fit, one at a time for an object. A pass that finds the check
  still running waits for the next; one that finds it finished reads its result from the pod's
  log, writes it, and deletes the Job; one whose result, or the cluster's own ranges, it cannot
  read now, it reads again at each pass for 5 minutes, and then 5 minutes after the last read, as
  `notReadSince` and `notReadAt` in the status record. The object is
  seen when it is added or changed, and again
  at the periodic list, every 30 seconds, on the replica that holds the lease.

  It reports one condition, `Fit`: `True` when every line of the check passed, and no listed
  range overlaps the cluster's own addresses (`Ehos.Operator.ClusterRanges`); `False` with the
  first line that failed; `Unknown` while it waits for a check.

  A database the settings mark gone for good (D-192) is not checked: no Job starts, and `Fit` is
  `False` with the reason `Gone`, with no result of an earlier check left in the status. A
  teardown on it drops nothing once the object reports it so
  (`Ehos.Operator.DeploymentController.Removal.External`).

  An object whose name the settings have not listed for an hour, which `notListedSince` in its
  status records, it deletes (D-187): the chart writes the object as a hook, which Helm does not
  delete when the entry leaves the list. The hour keeps it from deleting, during an upgrade, an
  object the chart wrote for an entry that the operator of the release before does not know yet;
  an operator of the release before that still leads an hour after an upgrade, the new one never
  ready, does delete it, and the next upgrade writes it again.
  """

  use Bonny.ControllerV2

  require Logger

  alias Bonny.Axn
  alias Ehos.Operator.{Binding, ClusterRanges, Condition, Kube, Place, ResourceCheck, Settings}
  alias Ehos.Operator.ResourceCheckJob

  # D-170: a check each hour.
  @every_seconds 3_600
  # #1737: a database that did not pass is checked again sooner, so the administrator who fixed
  # it, on the server or in its Secret, which changes no object, does not wait the hour; for an
  # hour after it stopped passing, so a password the server refuses is not tried every 5 minutes
  # for days, which a provider may lock the role or alert for.
  @unfit_every_seconds 300
  # #1649: a finished check whose result or the cluster's ranges could not be read is read at each
  # pass for this long, so a moment's error holds no deployment longer than before, and then this
  # long after the last read, not at every pass: each read lists the cluster's every node and pod.
  @unread_every_seconds 300
  # What a check's result puts in the status, each replaced by the next result's.
  @reported ["checks", "groups", "groupsOmitted", "serverVersion", "checkedWith"]
  # Far more than a result: 200 groups of 20 members, each a line of JSON.
  @log_bytes 1_048_576

  step(:handle_event)

  @doc "The watch this controller is given: every `EhosResource` in EHOS's namespace."
  @spec query() :: K8s.Operation.t()
  def query,
    do:
      K8s.Client.watch("#{Ehos.Cluster.group()}/v1alpha1", "EhosResource",
        namespace: Ehos.Cluster.namespace()
      )

  @doc "How long after a check the next one runs, in seconds."
  @spec every_seconds() :: pos_integer()
  def every_seconds, do: @every_seconds

  @doc "How long after a check that did not pass the next one runs, in seconds."
  @spec unfit_every_seconds() :: pos_integer()
  def unfit_every_seconds, do: @unfit_every_seconds

  @doc false
  @spec handle_event(Axn.t(), keyword()) :: Axn.t()
  def handle_event(%Axn{action: action, resource: object} = axn, _opts)
      when action in [:add, :modify, :reconcile] do
    with {:ok, settings} <- settings(),
         {:ok, entry} <- listed(settings, object),
         :checked <- gone(entry),
         :ok <- placed(axn.conn, object, settings),
         {:ok, entry} <- agreed(entry, agrees?(entry, object["spec"])),
         {:ok, jobs} <- jobs(axn.conn, object) do
      axn |> listed_again() |> checked(entry, settings, jobs)
    else
      :gone -> axn |> listed_again() |> gone_reported()
      {:unknown, reason, message} -> fit(axn, "Unknown", reason, message)
      {:not_listed, message} -> not_listed(axn, message, DateTime.utc_now())
      {:error, "ResourceMoved", message} -> fit(axn, "False", "ResourceMoved", message)
    end
  end

  def handle_event(axn, _opts), do: axn

  defp settings do
    case Settings.current().environment() do
      nil -> {:unknown, "NotConfigured", "The operator was given no settings."}
      settings -> {:ok, settings}
    end
  end

  # D-170: the chart's settings say what is checked; the object only asks for it. Its spec is
  # compared after the places of its bound deployments (D-196), so a move is said even before an
  # upgrade writes the object again; a database marked gone is checked for neither (D-192).
  defp listed(settings, %{"metadata" => %{"name" => name}}) do
    case Map.fetch(settings.external_resources, name) do
      :error ->
        {:not_listed,
         "The installation's values do not list #{name}, so the operator does not check it."}

      {:ok, entry} ->
        {:ok, entry}
    end
  end

  # D-196: a check runs as the managing role, and grants and takes back groups where it passes. It
  # runs only where every deployment bound here that says where its data was made says the place
  # the settings give: an entry no such deployment names may move. One decided before the place
  # was recorded says nothing, so that it can be deployed again once the check passes.
  defp placed(conn, %{"metadata" => %{"name" => name}}, settings) do
    case Kube.current().list(
           conn,
           "#{Ehos.Cluster.group()}/v1alpha1",
           "EhosDeployment",
           Ehos.Cluster.namespace(),
           %{Ehos.Cluster.resource_label() => name}
         ) do
      {:ok, deployments} ->
        deployments
        |> Enum.flat_map(&placed_binding(&1, name))
        |> Enum.find_value(:ok, &moved(&1, settings))

      {:error, reason} ->
        {:unknown, "NotRead",
         "The deployments bound to #{name} cannot be read: #{Ehos.Cluster.describe(reason)}."}
    end
  end

  defp placed_binding(deployment, name) do
    case Binding.from_deployment(deployment) do
      {:ok, %Binding{resource: ^name, location: %{}} = binding} -> [binding]
      _none -> []
    end
  end

  defp moved(binding, settings) do
    case Place.agrees(binding, settings) do
      :ok -> nil
      moved -> moved
    end
  end

  defp gone(%{gone: true}), do: :gone
  defp gone(_entry), do: :checked

  # D-192: the administrator says the database is gone for good: nothing is checked there, and
  # what an earlier check found no longer says anything of it.
  defp gone_reported(%Axn{resource: %{"metadata" => %{"name" => name}}} = axn) do
    generation = get_in(axn.resource, ["metadata", "generation"])

    axn
    |> Axn.update_status(fn status ->
      status
      |> Map.drop(["checkedAt", "notReadAt", "notReadSince" | @reported])
      |> Map.put("observedGeneration", generation)
    end)
    |> fit(
      "False",
      "Gone",
      "The installation's values mark #{name} gone for good, so the operator does not check " <>
        "it, and a teardown there drops nothing."
    )
  end

  defp agreed(entry, true), do: {:ok, entry}

  defp agreed(_entry, false),
    do:
      {:unknown, "SettingsDiffer",
       "The object and the operator's settings differ: an upgrade is under way."}

  @doc """
  Whether an `EhosResource`'s `spec` says what the operator's settings list for its name, `entry`:
  a check of one that differs checked another database, role or range (D-170).
  """
  @spec agrees?(Ehos.Operator.Environment.external_resource(), map()) :: boolean()
  def agrees?(entry, spec) do
    spec ==
      %{
        "provider" => "external",
        "version" => entry.version,
        "host" => entry.host,
        "port" => entry.port,
        "database" => entry.database,
        "addressRanges" => entry.address_ranges,
        "managingRoleSecret" => entry.managing_role_secret,
        "ca" => spec["ca"]
      }
      |> maybe_put("administratorRole", entry.administrator_role)
  end

  defp jobs(conn, %{"metadata" => %{"name" => name}}) do
    case Kube.current().list(
           conn,
           "batch/v1",
           "Job",
           Binding.data_namespace(),
           %{ResourceCheckJob.resource_label() => name}
         ) do
      {:ok, jobs} ->
        {:ok, jobs}

      {:error, reason} ->
        {:unknown, "NotRead", "The check Jobs cannot be read: #{Ehos.Cluster.describe(reason)}."}
    end
  end

  # A Job made for an earlier object of this name, which Helm's hook replaces at each upgrade,
  # reports nothing: it is deleted once it has finished.
  defp checked(axn, entry, settings, jobs) do
    uid = axn.resource["metadata"]["uid"]
    {own, earlier} = Enum.split_with(jobs, &(ResourceCheckJob.object_uid(&1) == uid))
    earlier |> Enum.filter(&finished?/1) |> Enum.each(&deleted(axn.conn, &1))
    passed(axn, entry, settings, Enum.split_with(own ++ earlier, &finished?/1), own)
  end

  # One check at a time: a running Job, its own or an earlier object's, is waited for.
  defp passed(axn, _entry, _settings, {_finished, [_running | _rest]}, _own), do: axn

  defp passed(axn, entry, settings, {_finished, []}, []), do: due(axn, entry, settings)

  # A result the API did not let it read is read again 5 minutes after, from the Job it keeps.
  defp passed(axn, entry, _settings, {_finished, []}, own) do
    if read_lately?(axn.resource["status"] || %{}) do
      axn
    else
      newest = Enum.max_by(own, &get_in(&1, ["metadata", "creationTimestamp"]))
      reported(axn, newest, entry, own)
    end
  end

  defp read_lately?(%{"notReadAt" => at, "notReadSince" => since}),
    do:
      seconds_since(since) >= @unread_every_seconds and seconds_since(at) < @unread_every_seconds

  defp read_lately?(_status), do: false

  # A time this replica cannot read, or one ahead of its clock, is not recent: it holds no read.
  defp seconds_since(at) when is_binary(at) do
    case DateTime.from_iso8601(at) do
      {:ok, at, _offset} -> old_unless_ahead(DateTime.diff(DateTime.utc_now(), at))
      {:error, _reason} -> :infinity
    end
  end

  defp seconds_since(_at), do: :infinity

  defp old_unless_ahead(seconds) when seconds < 0, do: :infinity
  defp old_unless_ahead(seconds), do: seconds

  defp due(axn, entry, settings) do
    if due?(axn.resource), do: started(axn, entry, settings), else: axn
  end

  defp finished?(job) do
    Enum.any?(
      get_in(job, ["status", "conditions"]) || [],
      &(&1["type"] in ["Complete", "Failed"] and &1["status"] == "True")
    )
  end

  defp due?(%{"metadata" => %{"generation" => generation}} = object) do
    status = object["status"] || %{}

    case {status["observedGeneration"], checked_at(status)} do
      {^generation, {:ok, at}} ->
        since = DateTime.diff(DateTime.utc_now(), at)
        since >= every(status) or (unrecorded?(status) and since >= @unfit_every_seconds)

      _never_for_this_generation ->
        true
    end
  end

  # #1720: a pass of a check that did not say what it signed in with, which an operator before it
  # wrote, provisions nothing; it is checked again 5 minutes after, not each pass, so a status
  # that never keeps it (a definition from before it) does not start a Job every 30 seconds.
  defp unrecorded?(status) do
    Enum.any?(status["conditions"] || [], &(&1["type"] == "Fit" and &1["status"] == "True")) and
      not is_map(status["checkedWith"])
  end

  defp every(status) do
    case Enum.find(status["conditions"] || [], &(&1["type"] == "Fit")) do
      %{"status" => "True"} ->
        @every_seconds

      %{"lastTransitionTime" => since} ->
        if recent?(since), do: @unfit_every_seconds, else: @every_seconds

      _no_condition ->
        @unfit_every_seconds
    end
  end

  # Whether the condition took its status less than an hour ago.
  defp recent?(since) when is_binary(since) do
    case DateTime.from_iso8601(since) do
      {:ok, at, _offset} -> DateTime.diff(DateTime.utc_now(), at) < @every_seconds
      {:error, _reason} -> false
    end
  end

  defp recent?(_since), do: false

  defp checked_at(%{"checkedAt" => at}) when is_binary(at) do
    case DateTime.from_iso8601(at) do
      {:ok, at, _offset} -> {:ok, at}
      {:error, _reason} -> :error
    end
  end

  defp checked_at(_status), do: :error

  defp started(axn, entry, settings) do
    %{"metadata" => %{"name" => name, "generation" => generation, "uid" => uid}} = axn.resource
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    job = ResourceCheckJob.job(name, uid, entry, generation, now, settings)

    case Kube.current().create(axn.conn, job) do
      result when result in [:ok, {:error, :already_exists}] ->
        axn |> read_afresh() |> running(name)

      {:error, reason} ->
        fit(
          axn,
          "Unknown",
          "NotStarted",
          "The check Job cannot be made: #{Ehos.Cluster.describe(reason)}."
        )
    end
  end

  # A new Job's result is read at each pass for 5 minutes, whatever an earlier one's did.
  defp read_afresh(%Axn{resource: %{"status" => %{"notReadSince" => _since}}} = axn),
    do: Axn.update_status(axn, &Map.drop(&1, ["notReadAt", "notReadSince"]))

  defp read_afresh(axn), do: axn

  # The first check of an object says so; a later one keeps what the last found until it ends.
  defp running(%{resource: %{"status" => %{"checkedAt" => _at}}} = axn, _name), do: axn
  defp running(axn, name), do: fit(axn, "Unknown", "Checking", "The check of #{name} is running.")

  # The newest finished Job's result, with the overlap of its ranges with the cluster's own; the
  # Jobs go once it is written.
  defp reported(axn, job, entry, jobs) do
    generation =
      job |> get_in(["metadata", "annotations", ResourceCheckJob.generation_annotation()])

    at = get_in(job, ["status", "startTime"]) || get_in(job, ["metadata", "creationTimestamp"])

    with {:ok, result} <- result(axn.conn, job),
         {:ok, overlap} <- overlap(axn.conn, entry) do
      result = Map.update!(result, "checks", &(&1 ++ [overlap]))
      Enum.each(jobs, &deleted(axn.conn, &1))
      written(axn, result, at, generation)
    else
      {:failed, message} ->
        Enum.each(jobs, &deleted(axn.conn, &1))

        axn
        |> Axn.update_status(
          &(&1
            |> Map.put("checkedAt", at)
            |> Map.drop(["notReadAt", "notReadSince"])
            |> observed(generation))
        )
        |> fit("False", "CheckFailed", message)

      {:unread, message} ->
        axn
        |> fit("Unknown", "NotRead", message)
        |> Axn.update_status(&not_read(&1, iso8601(DateTime.utc_now())))
    end
  end

  defp not_read(status, now),
    do: status |> Map.put("notReadAt", now) |> Map.put_new("notReadSince", now)

  defp written(axn, result, at, generation) do
    %{"checks" => lines} = result
    failed = if ResourceCheck.fit?(result), do: nil, else: Enum.find(lines, &(not &1["passed"]))

    axn
    |> Axn.update_status(fn status ->
      status
      |> Map.drop(["notReadAt", "notReadSince" | @reported])
      |> Map.merge(Map.take(result, @reported))
      |> Map.put("checkedAt", at)
      |> observed(generation)
    end)
    |> fitness(failed)
  end

  defp fitness(axn, nil),
    do: fit(axn, "True", "Fit", "Every line of the check passed.")

  defp fitness(axn, %{"name" => name, "message" => message}),
    do: fit(axn, "False", "Unfit", "#{name}: #{message}")

  defp observed(status, generation) when is_binary(generation) do
    case Integer.parse(generation) do
      {number, ""} -> Map.put(status, "observedGeneration", number)
      _other -> status
    end
  end

  defp observed(status, _generation), do: status

  defp result(conn, %{"metadata" => %{"name" => job}}) do
    with {:ok, [pod | _rest]} <- pods(conn, job),
         {:ok, log} <-
           Kube.current().log(conn, Binding.data_namespace(), pod["metadata"]["name"], @log_bytes),
         {:ok, result} <- ResourceCheckJob.result(log) do
      {:ok, result}
    else
      {:ok, []} ->
        {:failed, "The check Job #{job} ended without a pod."}

      :error ->
        {:failed, "The check Job #{job} ended without a result; its pod's log says why."}

      {:error, reason} ->
        {:unread, "The check's result cannot be read now: #{Ehos.Cluster.describe(reason)}."}
    end
  end

  defp pods(conn, job) do
    Kube.current().list(conn, "v1", "Pod", Binding.data_namespace(), %{
      "batch.kubernetes.io/job-name" => job
    })
  end

  # D-170: the chart does not know the cluster's own ranges, so the operator compares them here.
  defp overlap(conn, entry) do
    with {:ok, nodes} <- Kube.current().list_every(conn, "v1", "Node"),
         # Every pod, one that has ended included: its address comes from the same pool, which
         # nodes do not show where a cloud's network gives pods their addresses (#1649).
         {:ok, pods} <- Kube.current().list_every(conn, "v1", "Pod"),
         {:ok, cidrs} <-
           Kube.current().list_every(conn, "networking.k8s.io/v1", "ServiceCIDR") do
      overlap =
        entry.address_ranges
        |> ClusterRanges.overlaps(ClusterRanges.owned(nodes, pods, cidrs))
        |> overlap_line()

      {:ok, overlap}
    else
      {:error, reason} ->
        {:unread,
         "The cluster's own ranges cannot be read now: #{Ehos.Cluster.describe(reason)}."}
    end
  end

  defp overlap_line([]),
    do: line(true, "No listed range overlaps the cluster's own nodes, pods or services.")

  defp overlap_line(overlaps) do
    line(
      false,
      Enum.map_join(overlaps, " ", fn {range, what} -> "#{range} covers #{what}." end) <>
        " List the database's own subnets alone."
    )
  end

  defp line(passed, message), do: %{"name" => "overlap", "passed" => passed, "message" => message}

  defp deleted(conn, %{"metadata" => %{"name" => name}}) do
    case Kube.current().delete(conn, "batch/v1", "Job", Binding.data_namespace(), name) do
      result when result in [:ok, {:error, :not_found}] ->
        :ok

      {:error, reason} ->
        Logger.warning("Deleting the check Job #{name}: #{Ehos.Cluster.describe(reason)}")
    end
  end

  # D-187: deleted an hour after the settings stopped listing it, as its status records.
  defp not_listed(axn, message, now) do
    since = get_in(axn.resource, ["status", "notListedSince"])

    case since && DateTime.from_iso8601(since) do
      {:ok, at, _offset} ->
        if DateTime.diff(now, at) >= @every_seconds,
          do: object_deleted(axn),
          else: axn |> fit("False", "NotListed", message) |> not_listed_since(since)

      _none ->
        axn |> fit("False", "NotListed", message) |> not_listed_since(iso8601(now))
    end
  end

  defp listed_again(%Axn{resource: %{"status" => %{"notListedSince" => _since}}} = axn),
    do: Axn.update_status(axn, &Map.delete(&1, "notListedSince"))

  defp listed_again(axn), do: axn

  defp not_listed_since(axn, since),
    do: Axn.update_status(axn, &Map.put(&1, "notListedSince", since))

  # The object it read, by its uid: Helm may have written another of the same name meanwhile.
  defp object_deleted(%Axn{resource: %{"metadata" => %{"name" => name} = metadata}} = axn) do
    case Kube.current().delete_exact(
           axn.conn,
           "#{Ehos.Cluster.group()}/v1alpha1",
           "EhosResource",
           Ehos.Cluster.namespace(),
           name,
           metadata["uid"]
         ) do
      result when result in [:ok, {:error, :not_found}] ->
        Logger.info("EhosResource #{name}: not listed for an hour, deleted.")

      {:error, reason} ->
        Logger.warning("Deleting EhosResource #{name}: #{Ehos.Cluster.describe(reason)}")
    end

    axn
  end

  defp iso8601(at), do: at |> DateTime.truncate(:second) |> DateTime.to_iso8601()

  defp fit(axn, status, reason, message) do
    condition = %{
      "type" => "Fit",
      "status" => status,
      "reason" => reason,
      "message" => message,
      "observedGeneration" => get_in(axn.resource, ["metadata", "generation"])
    }

    now = iso8601(DateTime.utc_now())

    Axn.update_status(axn, fn status ->
      status
      |> Map.delete("notListedSince")
      |> Map.put("conditions", Condition.put(Map.get(status, "conditions", []), condition, now))
    end)
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)
end
