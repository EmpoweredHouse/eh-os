defmodule Ehos.Operator.DeploymentController.Removal do
  @moduledoc """
  Takes down what the operator made for a deleted deployment, before
  `Ehos.Operator.DeploymentController` releases its finalizer. Where its spec asks its data dropped
  and its environment is ephemeral, its workload stops and its data is dropped first (D-100). Then
  what the operator made for it goes, in the environment's namespace, in `ehos-addresses` and in
  `ehos-egress`; what holds data in `ehos-data` stays (D-54).
  """

  require Logger

  import Ehos.Operator.DeploymentController.Objects,
    only: [
      deleted: 6,
      deployment: 2,
      each: 2,
      application_of: 1,
      describe: 1,
      certificate_removed: 5
    ]

  alias Ehos.Operator.{Binding, BusProxy, Environment, Kube, Place, SessionRole, Workload}
  alias Ehos.Operator.DeploymentController.{Addresses, Bus, Egress, Jobs, Objects, Target}
  alias Ehos.Operator.DeploymentController.Removal.External

  @typedoc "What the removal deletes by name: an entry's objects, or an object by its kind."
  @type named :: {:entry, String.t()} | {String.t(), String.t(), String.t()}

  @data Binding.data_namespace()
  # A binding's roles and groups (D-171), each a DatabaseRole dropped at its reclaim.
  @roles [:owner, :app | Binding.groups()]
  # What the operator makes for a deployment in the environment's namespace, removed with it: the
  # workload first, so nothing runs while the rest goes.
  @made [
    {"apps/v1", "Deployment"},
    {"networking.k8s.io/v1", "Ingress"},
    {"v1", "Service"},
    {"networking.k8s.io/v1", "NetworkPolicy"},
    {"batch/v1", "Job"},
    {"v1", "Secret"}
  ]

  @doc """
  Ends every database session on `resource`'s binding (D-171): `:ok` once each one's role has
  lost its sign-in and its group and its object is deleted, before anything else of the removal.
  A role whose object stays being deleted, because it owns something, does not hold it.
  """
  @spec sessions_ended(K8s.Conn.t(), map()) :: Objects.result()
  def sessions_ended(conn, resource) do
    case installed_binding(resource) do
      %Binding{schema: schema} -> SessionRole.ended_on_schema(conn, schema, DateTime.utc_now())
      nil -> :ok
    end
  end

  @doc """
  Drops `resource`'s data, where its spec asks it and its environment is ephemeral.

  D-100, D-101: an ephemeral environment's data, dropped before what reaches it goes. On a
  database outside the installation, `Removal.External` drops the schema, its roles, groups and
  passwords, the schema by the reclaim Job (D-170). On an instance, first the
  workload stops (#642); then its entry in the apps Database, so CloudNativePG does not make the
  schema again; then the schema, by the reclaim Job as its owner, in the environment's namespace,
  which waits for this deployment to go (`Ehos.Operator.EnvironmentController`); then both roles
  and both groups (D-171), which CloudNativePG drops once their objects go with `delete`; then the
  roles' passwords in ehos-data. Each step is skipped once done, so a pass that stopped is
  finished by the next, and the finalizer is held until all are. The Job is skipped once both
  roles' objects are gone: they go only after it succeeded, and it could not log in without their
  passwords. Only in an
  environment that says it is ephemeral, and only a schema no other deployment names:
  `ehos_<app>_<env>` writes `-` as `_`, so two bindings can name one schema.

  On a database outside the installation that the chart marks gone for good, nothing is dropped
  there, and of the passwords only those go that the binding's confirmed copies show it wrote:
  the answer is `{:left, message}`, what was left (D-192).
  """
  @spec reclaimed(K8s.Conn.t(), map()) :: Objects.result() | {:left, String.t()}
  def reclaimed(conn, resource) do
    with %Binding{reclaim: true} = binding <- valid_binding(resource),
         :reclaim <- production_kept(conn, binding),
         :ok <- schema_not_shared(conn, binding, resource),
         :ok <- placed(binding) do
      if outside?(binding),
        do: outside_reclaimed(conn, binding, resource),
        else: installed_reclaimed(conn, binding, resource)
    else
      {:error, _reason, _message} = error -> error
      # Nothing to drop: no valid binding, a spec that does not ask it, or an environment that
      # keeps it. Any other answer raises, and the finalizer is held.
      nil -> :ok
      %Binding{reclaim: false} -> :ok
      :kept -> :ok
    end
  end

  # D-196: nothing is dropped, and no password deleted, but where the governance plane resolved the
  # binding. On a database marked gone, which drops nothing there, only the provider is asked.
  defp placed(binding) do
    with {:ok, settings} <- Target.settings() do
      if match?(%{gone: true}, Map.get(settings.external_resources, binding.resource)),
        do: Place.outside(binding, settings),
        else: Place.agrees(binding, settings, :removal)
    end
  end

  defp installed_reclaimed(conn, binding, resource) do
    with :ok <- each(@roles, &role_made_to_reclaim(conn, binding, &1)),
         :ok <- grants_stopped(conn, binding),
         :ok <- stopped(conn, resource),
         {:ok, settings} <- Target.settings(),
         :ok <- schema_entry_removed(conn, binding),
         :ok <- schema_dropped_unless_roles_gone(conn, binding, settings),
         :ok <- each(@roles, &role_dropped(conn, binding, &1)) do
      each([:owner, :app], fn role ->
        deleted(conn, "v1", "Secret", @data, Binding.secret_name(binding, role), "NotReclaimed")
      end)
    end
  end

  defp uid(resource), do: get_in(resource, ["metadata", "uid"]) || ""

  # D-170: on a database outside the installation the roles are not objects the operator can read,
  # so the provisioning Job, asked to remove, checks them, runs the reclaim Job only for a schema
  # of the binding's, and drops only the roles it marked when it made them. On one the chart marks
  # gone for good, nothing there is dropped (D-192).
  defp outside_reclaimed(conn, binding, resource) do
    with :ok <- grants_stopped(conn, binding),
         :ok <- stopped(conn, resource),
         {:ok, settings} <- Target.settings(),
         do: outside_dropped(conn, binding, resource, settings)
  end

  defp outside_dropped(conn, binding, resource, settings) do
    if match?(%{gone: true}, Map.get(settings.external_resources, binding.resource)) do
      External.left(conn, binding, settings)
    else
      External.dropped(conn, binding, settings, uid(resource), fn ->
        schema_dropped(conn, binding, settings)
      end)
    end
  end

  # #652: a grants Job still running holds CPU the reclaim Job needs, on a node that may have none
  # to spare, and only grants on a schema about to go: it is stopped first, its pod with it. Every
  # one of the binding's, not only the one this operator's settings name: one an earlier image or
  # pull credential started has another name. The reclaim Job carries the same labels, and stays.
  defp grants_stopped(conn, binding) do
    namespace = Binding.namespace(binding)

    case Kube.current().list(conn, "batch/v1", "Job", namespace, Binding.labels(binding)) do
      {:ok, jobs} ->
        jobs
        |> Enum.map(&get_in(&1, ["metadata", "name"]))
        |> Enum.filter(&grants_job?(&1, binding))
        |> each(&deleted(conn, "batch/v1", "Job", namespace, &1, "NotReclaimed"))

      {:error, error} ->
        {:error, "NotReclaimed", "Listing the grants Jobs: #{describe(error)}"}
    end
  end

  defp grants_job?(name, binding),
    do:
      is_binary(name) and String.starts_with?(name, "ehos-grants-") and
        name != Binding.reclaim_job_name(binding)

  # The workload stops before its data goes (#642). A workload still running holds the CPU the
  # reclaim Job asks for, which on a node with none to spare it never gets, and it would write to a
  # schema being dropped. Its Deployment is scaled to none and waited for: deleted, it would leave
  # its ReplicaSets to the garbage collector, still able to make a pod meanwhile. Then nothing
  # further is done while a pod its selector matches is left, terminating or not; one that stays
  # terminating on a node that is gone holds the removal until someone force-deletes it, so the
  # message names it. The Deployment, and what else the workload had made, go after the data
  # (`removed/3`): the Job needs the owner's password and the network rule to the instance.
  defp stopped(conn, resource) do
    case removal(resource) do
      {:ok, workload, _named} -> workload_stopped(conn, workload)
      :none -> :ok
    end
  end

  # Every Deployment of the workload: the one named after it, and any its labels name, which an
  # earlier version of EHOS may have named otherwise. Each is scaled to none in the same pass.
  defp workload_stopped(conn, workload) do
    with {:ok, deployments} <- deployments_of(conn, workload) do
      held =
        deployments
        |> Enum.map(&scaled_to_none(conn, workload, &1))
        |> Enum.find(&(&1 != :ok))

      held || pods_gone(conn, workload, deployments)
    end
  end

  defp deployments_of(conn, workload) do
    namespace = Workload.namespace(workload)

    with {:ok, named} <- deployment(conn, workload),
         {:ok, labelled} <-
           Kube.current().list(
             conn,
             "apps/v1",
             "Deployment",
             namespace,
             Workload.labels(workload)
           ) do
      # Listed, a built-in kind carries no kind or apiVersion, which a patch needs.
      listed =
        Enum.map(labelled, &Map.merge(%{"apiVersion" => "apps/v1", "kind" => "Deployment"}, &1))

      {:ok, Enum.uniq_by(List.wrap(named) ++ listed, &get_in(&1, ["metadata", "name"]))}
    else
      {:error, reason} -> not_stopped(workload, "Deployment", reason)
    end
  end

  defp scaled_to_none(_conn, workload, %{"spec" => %{"replicas" => 0}} = current) do
    if scaled_down?(current),
      do: :ok,
      else: stopping(workload, "its replicas are going")
  end

  defp scaled_to_none(conn, workload, current) do
    case Kube.current().merge(conn, current, %{"spec" => %{"replicas" => 0}}) do
      :ok -> stopping(workload, "it is scaled to none")
      {:error, reason} -> not_stopped(workload, "Deployment", reason)
    end
  end

  # The Deployment's controller has seen the change, and none of its replicas is left.
  defp scaled_down?(%{"metadata" => metadata} = current) do
    status = current["status"] || %{}

    (status["observedGeneration"] || 0) >= (metadata["generation"] || 0) and
      (status["replicas"] || 0) == 0
  end

  # A pod that has ended (evicted, refused by its node) runs nothing, and its ReplicaSet does not
  # delete it when scaled to none: only one that may still run holds the data.
  # By the workload's selector, and by each Deployment's own `matchLabels`, which one its labels
  # named may hold otherwise; its `matchExpressions` only narrow those, so what they leave out is
  # waited for too. One that selects by `matchExpressions` alone is not looked into: EHOS never
  # makes one, and only the operator may label a pod template as the application's. A Job's pod
  # (the reclaim Job's own, a grants Job) is never the workload's, so it never holds the stop.
  defp pods_gone(conn, workload, deployments) do
    namespace = Workload.namespace(workload)

    selectors =
      Enum.uniq([
        Workload.selector(workload)
        | for(
            deployment <- deployments,
            match = get_in(deployment, ["spec", "selector", "matchLabels"]),
            is_map(match) and match != %{},
            do: match
          )
      ])

    case pods_of(conn, namespace, selectors) do
      {:ok, pods} ->
        pods_stopped(workload, namespace, pods)

      {:error, reason} ->
        not_stopped(workload, "Pod", reason)
    end
  end

  defp pods_stopped(workload, namespace, pods) do
    case Enum.reject(pods, &(ended?(&1) or of_a_job?(&1))) do
      [] -> :ok
      left -> stopping(workload, pods_left(left, namespace))
    end
  end

  defp ended?(pod), do: get_in(pod, ["status", "phase"]) in ["Succeeded", "Failed"]

  defp of_a_job?(pod),
    do: Enum.any?(get_in(pod, ["metadata", "ownerReferences"]) || [], &(&1["kind"] == "Job"))

  defp pods_of(conn, namespace, selectors) do
    Enum.reduce_while(selectors, {:ok, []}, fn selector, {:ok, found} ->
      case Kube.current().list(conn, "v1", "Pod", namespace, selector) do
        {:ok, pods} ->
          {:cont, {:ok, Enum.uniq_by(found ++ pods, &get_in(&1, ["metadata", "name"]))}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
  end

  @named_pods 5

  defp pods_left(pods, namespace) do
    names = Enum.map(pods, &get_in(&1, ["metadata", "name"]))
    more = length(names) - @named_pods
    listed = Enum.join(Enum.take(names, @named_pods), ", ")
    listed = if more > 0, do: "#{listed} and #{more} more", else: listed

    if Enum.any?(pods, &get_in(&1, ["metadata", "deletionTimestamp"])),
      do:
        "pods left: #{listed}; one that stays terminating because its node is gone may be " <>
          "force-deleted once the node is confirmed down (kubectl delete pod --force -n " <>
          "#{namespace})",
      else: "pods left: #{listed}"
  end

  defp stopping(workload, why),
    do:
      {:error, "Stopping",
       "The workload #{workload.application} is stopping before its data is dropped: #{why}."}

  defp not_stopped(workload, kind, reason),
    do:
      {:error, "NotReclaimed",
       "Stopping the workload #{workload.application} (#{kind}): #{describe(reason)}"}

  # Only an environment that says it is ephemeral has its data dropped: one that is production,
  # says nothing, or is not found keeps it, whatever the deployment's spec says.
  defp production_kept(conn, binding) do
    case Target.ephemeral(conn, binding.environment) do
      :ephemeral ->
        :reclaim

      :not_ephemeral ->
        data_kept(binding, "an environment that is not ephemeral")

      :not_found ->
        data_kept(binding, "an environment that is not found")

      {:error, reason} ->
        {:error, "NotReclaimed", "EhosEnvironment #{binding.environment}: #{describe(reason)}"}
    end
  end

  defp data_kept(binding, environment) do
    Logger.warning(
      "Deployment #{binding.application}-#{binding.environment} asks its data dropped in " <>
        "#{environment}: it is kept."
    )

    :kept
  end

  # Another deployment that names the same schema and is not being removed holds its data.
  defp schema_not_shared(conn, binding, %{"metadata" => %{"name" => own}}) do
    case Kube.current().list(
           conn,
           "#{Ehos.Cluster.group()}/v1alpha1",
           "EhosDeployment",
           Ehos.Cluster.namespace(),
           %{Ehos.Cluster.schema_label() => binding.schema}
         ) do
      {:ok, deployments} ->
        if Enum.any?(deployments, &holds_schema?(&1, own)),
          do:
            {:error, "SchemaShared",
             "The schema #{binding.schema} is named by another deployment: it is kept."},
          else: :ok

      {:error, reason} ->
        {:error, "NotReclaimed", "Listing EhosDeployment: #{describe(reason)}"}
    end
  end

  defp holds_schema?(%{"metadata" => %{"name" => own}}, own), do: false

  defp holds_schema?(%{"metadata" => metadata}, _own),
    do: !Map.has_key?(metadata, "deletionTimestamp")

  # Before anything is changed, each role still there is this binding's, made to be dropped with
  # it: one made without the label is kept, as the admission policy would keep it anyway.
  defp role_made_to_reclaim(conn, binding, role) do
    {key, value} = Binding.reclaim_label()

    case role_found(conn, binding, role) do
      {:ok, nil} ->
        :ok

      {:ok, %{"metadata" => %{"labels" => %{^key => ^value} = labels}}} ->
        if Map.take(labels, Map.keys(Binding.labels(binding))) == Binding.labels(binding),
          do: :ok,
          else: role_kept(binding, role, "is another binding's")

      {:ok, _unlabelled} ->
        role_kept(binding, role, "was not made to be dropped")

      error ->
        error
    end
  end

  defp role_kept(binding, role, why),
    do:
      {:error, "RoleKept",
       "DatabaseRole #{Binding.role_object_name(binding, role)} #{why}: its data is kept."}

  defp schema_dropped_unless_roles_gone(conn, binding, settings) do
    with {:ok, owner} <- role_found(conn, binding, :owner),
         {:ok, app} <- role_found(conn, binding, :app) do
      if owner == nil and app == nil, do: :ok, else: schema_dropped(conn, binding, settings)
    end
  end

  defp role_found(conn, binding, role) do
    name = Binding.role_object_name(binding, role)

    case Kube.current().get(conn, "postgresql.cnpg.io/v1", "DatabaseRole", @data, name) do
      {:ok, object} -> {:ok, object}
      {:error, :not_found} -> {:ok, nil}
      {:error, reason} -> {:error, "NotReclaimed", "DatabaseRole #{name}: #{describe(reason)}"}
    end
  end

  defp schema_dropped(conn, binding, settings) do
    namespace = Binding.namespace(binding)
    name = Binding.reclaim_job_name(binding)

    case Kube.current().get(conn, "batch/v1", "Job", namespace, name) do
      {:error, :not_found} -> reclaim_started(conn, binding, settings, name)
      {:ok, job} -> reclaim_state(conn, job, binding, settings)
      {:error, reason} -> {:error, "NotReclaimed", "Job #{name}: #{describe(reason)}"}
    end
  end

  defp reclaim_started(conn, binding, settings, name) do
    # D-100: a reclaim runs only where the environment says it is ephemeral, and as its class.
    job = Binding.reclaim_job(%{binding | environment_type: :ephemeral}, settings)

    case Kube.current().create(conn, job) do
      result when result in [:ok, {:error, :already_exists}] ->
        {:error, "Reclaiming", "The reclaim Job #{name} is starting."}

      {:error, reason} ->
        {:error, "NotReclaimed", "Job #{name}: #{describe(reason)}"}
    end
  end

  defp reclaim_state(conn, job, binding, settings) do
    status = job["status"] || %{}
    namespace = Binding.namespace(binding)
    name = Binding.reclaim_job_name(binding)

    cond do
      (status["succeeded"] || 0) > 0 ->
        :ok

      # Deleted, with its pod, so the next pass runs it again.
      Jobs.failed?(status) ->
        with :ok <- deleted(conn, "batch/v1", "Job", namespace, name, "NotReclaimed"),
             do: reclaim_failed(conn, binding, settings, name)

      true ->
        Jobs.running(conn, job, {"Reclaiming", "ReclaimUnschedulable", "reclaim"})
    end
  end

  # D-170: on a database outside the installation, a reclaim Job that cannot reach it says so, as
  # the database's check last found it.
  defp reclaim_failed(conn, binding, settings, name) do
    unanswered =
      Environment.outside?(settings, binding.resource) &&
        External.unanswered(conn, binding.resource)

    unanswered || {:error, "ReclaimFailed", "The reclaim Job #{name} failed; it runs again."}
  end

  defp schema_entry_removed(conn, binding) do
    name = Binding.database_name(binding.resource)

    case Kube.current().get(conn, "postgresql.cnpg.io/v1", "Database", @data, name) do
      {:ok, database} -> entry_removed_from(conn, database, binding.schema, name)
      {:error, :not_found} -> :ok
      {:error, reason} -> {:error, "NotReclaimed", "Database #{name}: #{describe(reason)}"}
    end
  end

  defp entry_removed_from(conn, database, schema, name) do
    schemas = get_in(database, ["spec", "schemas"]) || []

    case Enum.reject(schemas, &(&1["name"] == schema)) do
      ^schemas ->
        :ok

      kept ->
        schemas_merged(conn, database, kept, name)
    end
  end

  defp schemas_merged(conn, database, kept, name) do
    case Kube.current().merge(conn, database, %{"spec" => %{"schemas" => kept}}) do
      :ok -> :ok
      {:error, reason} -> {:error, "NotReclaimed", "Database #{name}: #{describe(reason)}"}
    end
  end

  # Done once CloudNativePG has dropped the role and let its object go, not when it is asked to.
  defp role_dropped(conn, binding, role) do
    name = Binding.role_object_name(binding, role)

    case role_found(conn, binding, role) do
      {:ok, nil} ->
        :ok

      {:ok, %{"metadata" => %{"deletionTimestamp" => _}}} ->
        {:error, "Reclaiming", "CloudNativePG is dropping the role of DatabaseRole #{name}."}

      {:ok, object} ->
        role_deleted(conn, object, name)

      error ->
        error
    end
  end

  defp role_deleted(conn, object, name) do
    with :ok <- reclaim_policy_delete(conn, object, name),
         :ok <-
           deleted(conn, "postgresql.cnpg.io/v1", "DatabaseRole", @data, name, "NotReclaimed"),
         do: {:error, "Reclaiming", "DatabaseRole #{name} is deleted; its role is dropped next."}
  end

  defp reclaim_policy_delete(
         _conn,
         %{"spec" => %{"databaseRoleReclaimPolicy" => "delete"}},
         _name
       ),
       do: :ok

  defp reclaim_policy_delete(conn, object, name) do
    case Kube.current().merge(conn, object, %{
           "spec" => %{"databaseRoleReclaimPolicy" => "delete"}
         }) do
      :ok -> :ok
      {:error, reason} -> {:error, "NotReclaimed", "DatabaseRole #{name}: #{describe(reason)}"}
    end
  end

  @doc """
  What removing a deployment takes: everything its spec names, or, for one written before a field
  its kind now requires, what its application and environment name, with its binding when it has
  a valid one, and its entries by their labels.
  """
  @spec removal(map()) ::
          {:ok, Workload.t() | Workload.names(), [named()]}
          | :none
  def removal(resource) do
    case Workload.from_deployment(resource) do
      {:ok, workload} ->
        {:ok, workload, workload_names(workload) ++ binding_names(workload.binding)}

      {:error, _reason, _message} ->
        names_removal(resource)
    end
  end

  defp names_removal(resource) do
    case Workload.names(resource) do
      {:ok, names} ->
        {:ok, names, application_names(names) ++ binding_names(valid_binding(resource))}

      :error ->
        :none
    end
  end

  # D-170: the binding, unless the chart lists its resource as a database outside the installation,
  # where EHOS opens no data session, so no session's role is looked for. Without settings it is
  # taken as before.
  defp installed_binding(resource) do
    binding = valid_binding(resource)
    if binding && outside?(binding), do: nil, else: binding
  end

  defp outside?(%Binding{resource: name}) do
    case Target.settings() do
      {:ok, settings} -> Environment.outside?(settings, name)
      {:error, _reason, _message} -> false
    end
  end

  defp valid_binding(resource) do
    case Binding.from_deployment(resource) do
      {:ok, binding} -> binding
      _none -> nil
    end
  end

  @doc """
  Removes what the operator made for `workload`, and the objects in `named`.

  Found by the application's labels: a grants Job is named after the image that ran it, so one
  an earlier version of EHOS made goes too, and so does anything a later version names otherwise.
  And by the names it knows, whatever their labels: a workload, a password's copy or a network
  rule someone relabelled would otherwise outlive the deployment, unless another application's
  labels say it is that one's. The operator's settings are not needed, so a deployment still goes
  when they fail.
  """
  @spec removed(
          K8s.Conn.t(),
          Workload.t() | Workload.names(),
          [named()]
        ) :: Objects.result()
  def removed(conn, workload, named) do
    namespace = Workload.namespace(workload)
    labels = Workload.labels(workload)

    with :ok <- each(@made, fn {api, kind} -> removed_all(conn, api, kind, namespace, labels) end),
         :ok <- Addresses.addresses_removed(conn, labels),
         :ok <- Egress.egress_removed(conn, labels, "NotRemoved"),
         :ok <- Bus.bus_removed(conn, workload, "NotRemoved") do
      each(named, fn
        {:entry, name} -> entry_removed(conn, workload, namespace, name)
        {api, kind, name} -> deleted(conn, api, kind, namespace, name, "NotRemoved")
      end)
    end
  end

  defp application_names(names) do
    [
      {"apps/v1", "Deployment", names.application},
      {"networking.k8s.io/v1", "NetworkPolicy", Workload.network_policy_name(names)},
      {"networking.k8s.io/v1", "NetworkPolicy", Workload.egress_policy_name(names)},
      {"networking.k8s.io/v1", "NetworkPolicy", Workload.callers_policy_name(names)},
      {"networking.k8s.io/v1", "NetworkPolicy", BusProxy.policy_name(names)},
      {"v1", "Secret", Workload.secret_key_base_name(names)},
      {"v1", "Secret", Workload.sign_in_key_name(names)}
    ]
  end

  defp workload_names(workload) do
    application_names(workload) ++
      for serve <- workload.serves, do: {:entry, Workload.name(workload.application, serve)}
  end

  # An entry's Service, route and certificate, named as another application's may be: they go
  # unless that one's labels are on the Service or the route. Only what it found goes: a name found
  # free may be another application's by the time it is deleted. The certificate goes with the
  # Ingress, before it, and goes too where an earlier version's route was removed without it. The
  # route goes before its Service, as `@made` takes them: a pass that stops between the two leaves
  # no route to a Service that is gone.
  defp entry_removed(conn, workload, namespace, name) do
    kinds = [{"networking.k8s.io/v1", "Ingress"}, {"v1", "Service"}]

    with {:ok, found} <- found(conn, kinds, namespace, name) do
      if Enum.all?(found, &unowned_or_ours?(&1, workload)),
        do: entry_objects_removed(conn, namespace, name, found),
        else: :ok
    end
  end

  defp entry_objects_removed(conn, namespace, name, found) do
    with :ok <- each(found, &entry_object_removed(conn, namespace, name, &1)),
         do: certificate_removed(conn, "Ingress", namespace, name, "NotRemoved")
  end

  defp unowned_or_ours?({_api, _kind, object}, workload),
    do: application_of(object) in [nil, workload.application]

  defp entry_object_removed(conn, namespace, name, {api, kind, _object}) do
    with :ok <- certificate_removed(conn, kind, namespace, name, "NotRemoved"),
         do: deleted(conn, api, kind, namespace, name, "NotRemoved")
  end

  # What it found, in the order of `kinds`.
  defp found(conn, kinds, namespace, name) do
    Enum.reduce_while(kinds, {:ok, []}, fn {api, kind}, {:ok, found} ->
      case Kube.current().get(conn, api, kind, namespace, name) do
        {:ok, object} ->
          {:cont, {:ok, found ++ [{api, kind, object}]}}

        {:error, :not_found} ->
          {:cont, {:ok, found}}

        {:error, reason} ->
          {:halt, {:error, "NotRemoved", "#{kind} #{name}: #{describe(reason)}"}}
      end
    end)
  end

  defp binding_names(nil), do: []

  defp binding_names(binding) do
    [
      {"networking.k8s.io/v1", "NetworkPolicy", Binding.network_policy_name(binding)},
      {"v1", "Secret", Binding.secret_name(binding, :owner)},
      {"v1", "Secret", Binding.secret_name(binding, :app)}
    ]
  end

  defp labelled_removed(conn, api_version, kind, namespace, %{"metadata" => %{"name" => name}}) do
    with :ok <- certificate_removed(conn, kind, namespace, name, "NotRemoved"),
         do: deleted(conn, api_version, kind, namespace, name, "NotRemoved")
  end

  defp removed_all(conn, api_version, kind, namespace, labels) do
    case Kube.current().list(conn, api_version, kind, namespace, labels) do
      {:ok, objects} ->
        each(objects, &labelled_removed(conn, api_version, kind, namespace, &1))

      {:error, :not_found} ->
        :ok

      {:error, reason} ->
        {:error, "NotRemoved", "Listing #{kind} in #{namespace}: #{describe(reason)}"}
    end
  end
end
