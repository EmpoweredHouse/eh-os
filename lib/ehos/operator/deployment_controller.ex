defmodule Ehos.Operator.DeploymentController do
  @moduledoc """
  Realises `EhosDeployment` objects (D-54, D-55, D-56): the data binding first, then the workload.

  For a deployment whose `spec.data` names a resource and a schema, it first checks that the
  schema's roles, if they exist, are this application's in this environment (`RoleTaken`
  otherwise), and that a schema without them is not one kept from an earlier binding
  (`SchemaLeft`), then makes what `Ehos.Operator.Binding` lists, in this order:

    1. each role's password: its copy in the environment's namespace first, which it reads to
       know the password again, marked pending until the Secret in `ehos-data`, which it never
       reads, is written with the same password;
    2. the two `DatabaseRole`s;
    3. the schema, as an entry of the resource's `apps` `Database`, which it adds to and never
       removes from;
    4. the rule that lets the application's pods reach the instance;
    5. once CloudNativePG reports the roles applied for their current generation, and the schema
       applied, the grants Job.

  It reports the condition `DataReady`: `True` once the grants Job has succeeded, or for a
  deployment that needs no database; `False` with the step it stopped at otherwise.

  Once the data is in place, so a migration never runs before the grants, it applies what
  `Ehos.Operator.Workload` lists: `SECRET_KEY_BASE`'s Secret, made once; for a workload that
  signs people in (its spec has `signIn`, D-69), reads the people (`people: read`, D-81) or
  sends mail (`mail`, D-140), its
  client key's Secret, made once too, whose
  public half it reports as `clientKey` (D-68), or `SignInKeyInvalid` when the Secret holds no
  such key; a `Service` per entry the deployment serves; an `Ingress` per public one; the rule
  admitting the ingress controller to them; and the `Deployment`, whose pods name the client
  key's `kid`; before the `Deployment`, for a deployment whose spec has `secrets` (D-99), their
  Secret, read from OpenBao with the operator's own role and written once, immutable
  (`SecretsUnavailable` while OpenBao does not answer, `SecretNotFound` for a version it does not
  hold), and, once the spec is the one last available, the removal of the application's secrets'
  Secrets it no longer names. A `Service` or an `Ingress` carrying the workload's labels
  that the spec no longer names is removed. It reports the condition `Ready`: `True` once all of it is applied, `False`
  with the step it stopped at otherwise. Periodic reconciliation, every 30 seconds, tries again.

  How the rollout went is `Ehos.Operator.Rollout`'s to say (D-65): each pass reads the `Deployment`
  before it applies anything, to see whether the spec's rollout stalled, and again after, to
  write `image`, `Available` and `Progressing`, and the spec once it is available,
  `lastAvailable`. A rollout reported stalled is recorded, `stalled`, and the
  workload made from `lastAvailable` is applied in place of the spec's from then on, until a new
  spec; with none, the spec's `Deployment` is scaled to zero, which stops its migration.

  The status keeps the grants Job that succeeded, `grantsJob`, so a later pass writes no password
  and runs no Job again, and the Job may go with its TTL. A Job that failed is removed with the passwords' copies, which is the one cause the
  operator can remove, since it cannot read the passwords in `ehos-data`: the next pass writes new
  ones in both places and runs it again.

  A deployment carries the operator's finalizer. When it is deleted, the operator removes what it
  made in the environment's namespace, the workload, its Services, routes and keys, the network
  rules, the grants Jobs and the passwords' copies that carry the application's labels, whatever
  their names, and those it names, whatever their labels.
  It keeps what holds data in `ehos-data`: the roles, their passwords and the schema are kept, as
  their objects' reclaim policies say (D-54). Deploying the application there again writes new
  passwords, which CloudNativePG reloads. D-100: a deployment whose spec asks its data dropped, in
  an environment that says it is ephemeral, has its schema, roles and passwords dropped first,
  unless another deployment names the same schema.
  """

  use Bonny.ControllerV2

  require Logger

  import Ehos.Operator.DeploymentController.Objects,
    only: [deleted: 6, each: 2, application_of: 1, describe: 1]

  alias Bonny.Axn
  alias Ehos.Operator.{Binding, Condition, Kube, Rollout, Workload}
  alias Ehos.Operator.DeploymentController.{Addresses, Apply, Data, Egress, Jobs, Secrets, Target}

  @finalizer "ehos.empowered.house/deployment"
  @data Binding.data_namespace()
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

  step(:finalize)
  step(Bonny.Pluggable.SkipObservedGenerations)
  step(:handle_event)

  @doc "The finalizer every `EhosDeployment` carries while the operator holds what it made."
  @spec finalizer() :: String.t()
  def finalizer, do: @finalizer

  @doc false
  @spec finalize(Axn.t(), keyword()) :: Axn.t()
  def finalize(%Axn{action: action, resource: %{"metadata" => metadata}} = axn, _opts)
      when action in [:add, :modify, :reconcile] and is_map_key(metadata, "deletionTimestamp") do
    if @finalizer in List.wrap(metadata["finalizers"]) do
      axn |> remove() |> Pluggable.Token.halt()
    else
      Pluggable.Token.halt(axn)
    end
  end

  def finalize(axn, _opts), do: axn

  @doc false
  @spec handle_event(Axn.t(), keyword()) :: Axn.t()
  def handle_event(%Axn{action: action} = axn, _opts)
      when action in [:add, :modify, :reconcile] do
    result =
      with {:ok, axn} <- hold(axn),
           {:ok, settings} <- Target.settings(),
           {:ok, workload} <- Workload.from_deployment(axn.resource),
           {:ok, namespace_uid} <- Target.environment(axn.conn, workload.environment, settings),
           {:ok, workload} <- Target.typed(axn.conn, workload),
           {workload, refusal} = Workload.servable(workload, settings),
           {:ok, axn} <- data(axn, workload.binding, settings),
           {:ok, axn, source} <- rollout(axn, workload),
           {:ok, applied, source} <- source_workload(axn, workload, source),
           {:ok, client_key, move} <-
             applied_workload(axn, applied, settings, source, namespace_uid) do
        axn =
          axn
          |> observed(applied, source)
          |> Secrets.client_key(client_key)
          |> Addresses.domains_reported(applied, settings, namespace_uid)

        # D-117, #828: after the rollout is observed, so a move that waits holds nothing back.
        # D-155: a mapping left out is said once the rest is applied.
        case {move.(), refusal} do
          {:ok, :ok} -> {:ok, axn}
          {:ok, {:error, reason, message}} -> {:error, axn, reason, message}
          {{:error, reason, message}, _refusal} -> {:error, axn, reason, message}
        end
      else
        # Before the data was looked at: neither is ready, for the same reason.
        {:error, reason, message} ->
          {:error, condition(axn, "DataReady", "False", reason, message), reason, message}

        {:error, %Axn{} = axn, reason, message} ->
          {:error, axn, reason, message}
      end

    case result do
      {:ok, axn} ->
        axn
        |> condition(
          "Ready",
          "True",
          "Applied",
          "The workload, its Services and routes are applied."
        )
        |> announce(action)

      {:error, axn, reason, message} ->
        Logger.info("Deployment #{axn.resource["metadata"]["name"]}: #{reason}: #{message}")

        axn
        # A key the Secret no longer holds is not reported as the client's.
        |> then(&if(reason == "SignInKeyInvalid", do: Secrets.client_key(&1, nil), else: &1))
        |> condition("Ready", "False", reason, message)
        |> announce(action, reason: reason, message: message)
    end
  end

  def handle_event(%Axn{action: :delete} = axn, _opts), do: axn

  defp hold(%Axn{resource: resource} = axn) do
    finalizers = List.wrap(resource["metadata"]["finalizers"])

    if @finalizer in finalizers do
      {:ok, axn}
    else
      case Kube.current().put_finalizers(axn.conn, resource, [@finalizer | finalizers]) do
        :ok -> {:ok, put_in(axn.resource["metadata"]["finalizers"], [@finalizer | finalizers])}
        {:error, reason} -> {:error, "FinalizerNotAdded", describe(reason)}
      end
    end
  end

  # The data binding, reported as DataReady, and done before the workload, whose migration needs
  # its grants. `hold/1` has run first, so a deployment with no database carries the finalizer too.
  defp data(axn, nil, _settings),
    do:
      {:ok,
       condition(axn, "DataReady", "True", "NoDatabase", "The deployment needs no database.")}

  defp data(axn, binding, settings) do
    case Data.provision(axn.conn, binding, settings, granted(axn.resource)) do
      {:ok, job} ->
        {:ok,
         axn
         |> granted(job)
         |> condition(
           "DataReady",
           "True",
           "Provisioned",
           "The schema, its two roles and their grants are in place."
         )}

      {:error, reason, message} ->
        {:error, condition(axn, "DataReady", "False", reason, message), reason, message}
    end
  end

  # D-65: what the Deployment says before this pass applies anything. A rollout of the current
  # spec that it reports stalled is recorded, and the spec that was last available is applied in
  # its place from now on, or, with none, the spec's Deployment with no replica.
  defp rollout(%Axn{resource: resource} = axn, workload) do
    case deployment(axn.conn, workload) do
      {:ok, current} ->
        case Rollout.next(resource, current) do
          {:stalled, source} ->
            Logger.warning("Deployment #{resource["metadata"]["name"]}: its rollout stalled")
            {:ok, Axn.update_status(axn, &Rollout.stall(&1, resource)), source}

          {:ok, source} ->
            {:ok, axn, source}
        end

      {:error, reason} ->
        {:error, axn, "DeploymentNotRead", describe(reason)}
    end
  end

  # The workload's Deployment, or nil when there is none yet.
  defp deployment(conn, workload) do
    case Kube.current().get(
           conn,
           "apps/v1",
           "Deployment",
           Workload.namespace(workload),
           workload.application
         ) do
      {:ok, deployment} -> {:ok, deployment}
      {:error, :not_found} -> {:ok, nil}
      {:error, reason} -> {:error, reason}
    end
  end

  # The workload made from the spec, or from the one put back in its place. A kept spec this
  # version of the operator would not make anything from, or one that asks to be seeded where the
  # environment does not say it is ephemeral (D-98), leaves the stalled one with no replica: its
  # migration is not run again either way.
  defp source_workload(axn, workload, {:restore, spec} = source) do
    with {:ok, restored} <- Workload.from_deployment(Map.put(axn.resource, "spec", spec)),
         {:ok, restored} <- Target.typed(axn.conn, restored) do
      # D-135 (#902): only the hosts both specs name. One the stalled deployment dropped is refused
      # at once; one it added, only once its rollout is available. D-155 (#1250): the mappings are
      # the governance plane's, not the deployment's: those of the spec, for each entry the
      # restored one serves publicly too.
      {:ok,
       %{
         restored
         | egress: Enum.filter(restored.egress, &(&1 in workload.egress)),
           domains: Enum.filter(workload.domains, &public_entry?(restored, &1.entry))
       }, source}
    else
      # The environment could not be asked: this pass fails, and the next one asks again.
      {:error, "EnvironmentNotReady", _message} = error ->
        error

      {:error, reason, message} ->
        Logger.warning(
          "The spec kept for #{axn.resource["metadata"]["name"]}: #{reason}: #{message}"
        )

        source_workload(axn, workload, :scaled_to_zero)
    end
  end

  # With no replica, its proxy has nothing to serve, and no host a stalled spec added is admitted
  # (D-135, #902).
  defp source_workload(_axn, workload, :scaled_to_zero),
    do: {:ok, %{workload | egress: []}, :scaled_to_zero}

  defp source_workload(_axn, workload, source), do: {:ok, workload, source}

  defp public_entry?(workload, entry),
    do: Enum.any?(workload.serves, &(&1.name == entry and &1.public))

  # D-55, D-65: what the Deployment, as this pass left it, and its pods report goes into the
  # status, with the spec kept once it is available. When either cannot be read, this pass reports
  # nothing, and the status keeps what the last one said.
  defp observed(%Axn{resource: resource} = axn, workload, source) do
    namespace = Workload.namespace(workload)

    with {:ok, current} <- deployment(axn.conn, workload),
         {:ok, pods} <-
           Kube.current().list(axn.conn, "v1", "Pod", namespace, Workload.selector(workload)) do
      observation = Rollout.observe(current, pods)
      now = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()
      Axn.update_status(axn, &Rollout.status(&1, resource, source, observation, now))
    else
      {:error, reason} ->
        Logger.warning("Observing #{resource["metadata"]["name"]}'s rollout: #{describe(reason)}")
        axn
    end
  end

  # The data is in place by now, and its condition and grants Job stay in the status whatever the
  # workload's step answers: a pass that loses them would run the grants again.
  defp applied_workload(axn, workload, settings, source, namespace_uid) do
    case Apply.workload(axn.conn, axn.resource, workload, settings, source, namespace_uid) do
      {:error, reason, message} -> {:error, axn, reason, message}
      applied -> applied
    end
  end

  # The grants Job that last succeeded, which the status keeps once the Job is gone (its TTL).
  defp granted(%{"status" => %{"grantsJob" => job}}) when is_binary(job), do: job
  defp granted(_resource), do: nil

  defp granted(axn, job), do: Axn.update_status(axn, &Map.put(&1, "grantsJob", job))

  # What it made in the environment's namespace goes; what holds data in ehos-data stays (D-54),
  # unless the spec asks it dropped, which it is first (D-100). A deployment whose names are not
  # ones the operator writes had nothing made for it.
  defp remove(%Axn{resource: resource, conn: conn} = axn) do
    result =
      with :ok <- reclaimed(conn, resource) do
        case removal(resource) do
          {:ok, workload, named} -> removed(conn, workload, named)
          :none -> :ok
        end
      end

    case result do
      :ok ->
        release(axn)

      # #652: the hold is written to the object as well as logged, so `kubectl describe` says what
      # the removal waits for. Written here: this pass's pipeline is
      # halted (`finalize/2`), so bonny's own status step does not run after it. A hold that has
      # not changed writes the same status, which makes no event.
      {:error, reason, message} ->
        Logger.warning("Deployment #{resource["metadata"]["name"]}: #{message}")
        held = condition(axn, "Removed", "False", reason, message)
        written = put_in(resource["status"], held.status)

        case Kube.current().apply_status(conn, written) do
          :ok ->
            held

          {:error, error} ->
            Logger.warning(
              "Writing #{resource["metadata"]["name"]}'s hold to its status: #{describe(error)}"
            )

            held
        end
    end
  end

  # D-100, D-101: an ephemeral environment's data, dropped before what reaches it goes. First the
  # workload stops (#642); then its entry in the apps Database, so CloudNativePG does not make the
  # schema again; then the schema, by the reclaim Job as its owner, in the environment's namespace,
  # which waits for this deployment to go (`Ehos.Operator.EnvironmentController`); then both roles,
  # which CloudNativePG drops once their objects go with `delete`; then their passwords in
  # ehos-data. Each step is skipped once done, so a pass that stopped is finished by the next, and
  # the finalizer is held until all are. The Job is skipped once both roles' objects are gone: they
  # go only after it succeeded, and it could not log in without their passwords. Only in an
  # environment that says it is ephemeral, and only a schema no other deployment names:
  # `ehos_<app>_<env>` writes `-` as `_`, so two bindings can name one schema.
  defp reclaimed(conn, resource) do
    with %Binding{reclaim: true} = binding <- valid_binding(resource),
         :reclaim <- production_kept(conn, binding),
         :ok <- schema_not_shared(conn, binding, resource),
         :ok <- each([:owner, :app], &role_made_to_reclaim(conn, binding, &1)),
         :ok <- grants_stopped(conn, binding),
         :ok <- stopped(conn, resource),
         {:ok, settings} <- Target.settings(),
         :ok <- schema_entry_removed(conn, binding),
         :ok <- schema_dropped_unless_roles_gone(conn, binding, settings),
         :ok <- each([:owner, :app], &role_dropped(conn, binding, &1)) do
      each([:owner, :app], fn role ->
        deleted(conn, "v1", "Secret", @data, Binding.secret_name(binding, role), "NotReclaimed")
      end)
    else
      {:error, _reason, _message} = error -> error
      _nothing_to_drop -> :ok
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
        case Enum.reject(pods, &(ended?(&1) or of_a_job?(&1))) do
          [] -> :ok
          left -> stopping(workload, pods_left(left, namespace))
        end

      {:error, reason} ->
        not_stopped(workload, "Pod", reason)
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
      {:ok, job} -> reclaim_state(conn, job, namespace, name)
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

  defp reclaim_state(conn, job, namespace, name) do
    status = job["status"] || %{}

    cond do
      (status["succeeded"] || 0) > 0 ->
        :ok

      # Deleted, with its pod, so the next pass runs it again.
      Jobs.failed?(status) ->
        with :ok <- deleted(conn, "batch/v1", "Job", namespace, name, "NotReclaimed"),
             do: {:error, "ReclaimFailed", "The reclaim Job #{name} failed; it runs again."}

      true ->
        Jobs.running(conn, job, {"Reclaiming", "ReclaimUnschedulable", "reclaim"})
    end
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
        case Kube.current().merge(conn, database, %{"spec" => %{"schemas" => kept}}) do
          :ok -> :ok
          {:error, reason} -> {:error, "NotReclaimed", "Database #{name}: #{describe(reason)}"}
        end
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
        with :ok <- reclaim_policy_delete(conn, object, name),
             :ok <-
               deleted(conn, "postgresql.cnpg.io/v1", "DatabaseRole", @data, name, "NotReclaimed"),
             do:
               {:error, "Reclaiming",
                "DatabaseRole #{name} is deleted; its role is dropped next."}

      error ->
        error
    end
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

  # What removing a deployment takes: everything its spec names, or, for one written before a field
  # its kind now requires, what its application and environment name, with its binding when it has
  # a valid one, and its entries by their labels.
  defp removal(resource) do
    case Workload.from_deployment(resource) do
      {:ok, workload} ->
        {:ok, workload, workload_names(workload) ++ binding_names(workload.binding)}

      {:error, _reason, _message} ->
        case Workload.names(resource) do
          {:ok, names} ->
            {:ok, names, application_names(names) ++ binding_names(valid_binding(resource))}

          :error ->
            :none
        end
    end
  end

  defp valid_binding(resource) do
    case Binding.from_deployment(resource) do
      {:ok, binding} -> binding
      _none -> nil
    end
  end

  # Found by the application's labels: a grants Job is named after the image that ran it, so one
  # an earlier version of EHOS made goes too, and so does anything a later version names otherwise.
  # And by the names it knows, whatever their labels: a workload, a password's copy or a network
  # rule someone relabelled would otherwise outlive the deployment, unless another application's
  # labels say it is that one's. The operator's settings are not needed, so a deployment still goes
  # when they fail.
  defp removed(conn, workload, named) do
    namespace = Workload.namespace(workload)
    labels = Workload.labels(workload)

    with :ok <- each(@made, fn {api, kind} -> removed_all(conn, api, kind, namespace, labels) end),
         :ok <- Addresses.addresses_removed(conn, labels),
         :ok <- Egress.egress_removed(conn, labels, "NotRemoved") do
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
  # Ingress, before it, and goes too where an earlier version's route was removed without it.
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
         do: Addresses.certificate_removed(conn, "Ingress", namespace, name, "NotRemoved")
  end

  defp unowned_or_ours?({_api, _kind, object}, workload),
    do: application_of(object) in [nil, workload.application]

  defp entry_object_removed(conn, namespace, name, {api, kind, _object}) do
    with :ok <- Addresses.certificate_removed(conn, kind, namespace, name, "NotRemoved"),
         do: deleted(conn, api, kind, namespace, name, "NotRemoved")
  end

  defp found(conn, kinds, namespace, name) do
    Enum.reduce_while(kinds, {:ok, []}, fn {api, kind}, {:ok, found} ->
      case Kube.current().get(conn, api, kind, namespace, name) do
        {:ok, object} ->
          {:cont, {:ok, [{api, kind, object} | found]}}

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
    with :ok <- Addresses.certificate_removed(conn, kind, namespace, name, "NotRemoved"),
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

  defp release(%Axn{resource: resource} = axn) do
    finalizers = List.delete(List.wrap(resource["metadata"]["finalizers"]), @finalizer)

    case Kube.current().put_finalizers(axn.conn, resource, finalizers) do
      result when result in [:ok, {:error, :not_found}] ->
        axn

      {:error, reason} ->
        Logger.warning(
          "Cannot remove the finalizer of #{resource["metadata"]["name"]}: #{describe(reason)}"
        )

        axn
    end
  end

  defp condition(axn, type, status, reason, message) do
    condition = %{
      "type" => type,
      "status" => status,
      "reason" => reason,
      "message" => message,
      "observedGeneration" => get_in(axn.resource, ["metadata", "generation"])
    }

    now = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

    Axn.update_status(axn, fn status ->
      Map.put(
        status,
        "conditions",
        Condition.put(Map.get(status, "conditions", []), condition, now)
      )
    end)
  end

  defp announce(axn, action, failure \\ nil)
  defp announce(axn, :reconcile, _failure), do: axn

  defp announce(axn, _action, nil),
    do: Axn.success_event(axn, reason: "Applied", message: "The deployment is applied.")

  defp announce(axn, _action, failure), do: Axn.failure_event(axn, failure)
end
