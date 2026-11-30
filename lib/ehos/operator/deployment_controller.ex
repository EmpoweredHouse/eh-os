defmodule Ehos.Operator.DeploymentController do
  @moduledoc """
  Realises `EhosDeployment` objects (D-55): the data binding first, then the workload.

  For a deployment whose `spec.data` names a resource and a schema, it first checks that the
  schema's roles, if they exist, are this application's in this environment (`RoleTaken`
  otherwise), and that a schema without them is not one kept from an earlier binding
  (`SchemaLeft`), then makes what `Ehos.Operator.Binding` lists, in this order:

    1. each role's password: its copy in the environment's namespace first, which it reads to
       know the password again, marked pending until the Secret in `ehos-data`, which it never
       reads, is written with the same password;
    2. the `DatabaseRole`s of the two roles and the two groups (D-171);
    3. the schema, as an entry of the resource's `apps` `Database`, which it adds to and never
       removes from;
    4. the rule that lets the application's pods reach the instance;
    5. once CloudNativePG reports the roles applied for their current generation, and the schema
       applied, the grants Job.

  It reports the condition `DataReady`: `True` once the grants Job has succeeded, or for a
  deployment that needs no database; `False` with the step it stopped at otherwise.

  Once the data is in place, so a migration never runs before the grants, it applies what
  `Ehos.Operator.Workload` lists: `SECRET_KEY_BASE`'s Secret, made once; for a workload that
  signs people in (its spec has `signIn`), reads the people (`people: read`) or sends mail
  (`mail`), its client key's Secret, made once too, whose public half it reports as `clientKey`,
  or `SignInKeyInvalid` when the Secret holds no such key; a `Service` per entry the deployment
  serves; an `Ingress` per public one; the rule admitting the ingress controller to them; and the
  `Deployment`, whose pods name the client key's `kid`. Before the `Deployment`, for a deployment
  whose spec has `secrets`, it writes their Secret, read from OpenBao with the operator's own role
  and written once, immutable (`SecretsUnavailable` while OpenBao does not answer,
  `SecretNotFound` for a version it does not hold). After the `Deployment`, once the spec is the
  one last available, it removes the application's secrets' Secrets it no longer names. A `Service` or an `Ingress`
  carrying the workload's labels that the spec no longer names is removed. It reports the
  condition `Ready`: `True` once all of it is applied, `False` with the step it stopped at
  otherwise. Periodic reconciliation, every 30 seconds, tries again.

  How the rollout went is `Ehos.Operator.Rollout`'s to say (D-65): each pass reads the `Deployment`
  before it applies anything, to see whether the spec's rollout stalled, and again after, to
  write `image`, `Available` and `Progressing`, and the spec once it is available,
  `lastAvailable`. A rollout reported stalled is recorded, `stalled`, and the workload made from
  `lastAvailable` is applied in place of the spec's from then on, until a new spec; with none, the
  spec's `Deployment` is scaled to zero, which stops its migration.

  The status keeps the grants Job that succeeded, `grantsJob`, so a later pass writes no password
  and runs no Job again, and the Job may go with its TTL. A Job that failed is removed with the
  passwords' copies, which is the one cause the operator can remove, since it cannot read the
  passwords in `ehos-data`: the next pass writes new ones in both places and runs it again.

  A deployment carries the operator's finalizer. When it is deleted, the operator first ends the
  database sessions on its binding (`Ehos.Operator.SessionRole`, D-171), then removes what it
  made in the environment's namespace, the workload, its Services, routes and keys, the network
  rules, the grants Jobs and the passwords' copies that carry the application's labels, whatever
  their names, and those it names, whatever their labels. It keeps what holds data in
  `ehos-data`: the roles, their passwords and the schema are kept, as their objects' reclaim
  policies say. Deploying the application there again writes new passwords, which CloudNativePG
  reloads. A deployment whose spec asks its data dropped, in an environment that says it is
  ephemeral, has its schema, roles and passwords dropped first, unless another deployment names
  the same schema.
  """

  use Bonny.ControllerV2

  require Logger

  import Ehos.Operator.DeploymentController.Objects, only: [deployment: 2, describe: 1]

  alias Bonny.Axn
  alias Ehos.Operator.{Condition, Environment, Kube, Rollout, Workload}

  alias Ehos.Operator.DeploymentController.{
    Addresses,
    Apply,
    Bus,
    Data,
    Removal,
    Secrets,
    SessionsFirst,
    Target
  }

  @finalizer "ehos.empowered.house/deployment"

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
           {:ok, object} <- Target.object(axn.conn, workload.environment),
           {:ok, namespace_uid} <-
             Target.environment(axn.conn, workload.environment, settings, object),
           {:ok, workload} <- Target.typed(workload, object),
           {workload, refusal} = Workload.servable(workload, settings),
           :ok <- events_fit(axn, workload, settings, object),
           {:ok, axn, source} <- rollout(axn, workload),
           {:ok, applied, source} <- source_workload(axn, workload, source, object),
           {:ok, plan} <- bus_planned(axn, applied, settings, source, object),
           {:ok, axn} <- data(axn, workload.binding, settings),
           {:ok, axn} <- sessions_first(axn, workload.binding, settings),
           {:ok, bus_refusal} <- bus_proxy(axn, plan),
           {:ok, client_key, move} <-
             applied_workload(axn, applied, settings, source, namespace_uid) do
        axn =
          axn
          |> observed(applied, source)
          |> Secrets.client_key(client_key)
          |> Addresses.domains_reported(applied, settings, namespace_uid)

        # D-117, #828: after the rollout is observed, so a move that waits holds nothing back.
        # D-155: a mapping left out is said once the rest is applied.
        outcome(axn, move.(), first_refusal(refusal, bus_refusal))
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

  defp outcome(axn, :ok, :ok), do: {:ok, axn}
  defp outcome(axn, :ok, {:error, reason, message}), do: {:error, axn, reason, message}
  defp outcome(axn, {:error, reason, message}, _refusal), do: {:error, axn, reason, message}

  defp first_refusal(:ok, refusal), do: refusal
  defp first_refusal(refusal, _later), do: refusal

  # #2001: a version that holds more events than its bus proxy may is refused before its data or
  # sessions are touched; `Ready` alone says so. #2009: the proxy of the version in force is kept,
  # or removed where that version uses no events.
  defp events_fit(axn, workload, settings, object) do
    case Bus.version_fits(axn.conn, axn.resource, workload, settings, object) do
      :ok -> :ok
      {:error, reason, message} -> {:error, axn, reason, message}
    end
  end

  # D-206, #2009: what the bus proxy is to hold is read, and the versions whose pods may run
  # together checked, before the data or sessions are touched; it is applied after them.
  defp bus_planned(axn, workload, settings, source, object) do
    case Bus.planned(axn.conn, axn.resource, workload, settings, source, object) do
      {:ok, plan} -> {:ok, plan}
      {:error, reason, message} -> {:error, axn, reason, message}
    end
  end

  # D-206: the bus proxy, widened to what the applied spec publishes, before its pods start.
  defp bus_proxy(axn, plan) do
    case Bus.bus_proxy(axn.conn, plan) do
      {:ok, refusal} -> {:ok, refusal}
      {:error, reason, message} -> {:error, axn, reason, message}
    end
  end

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
           "The schema, its two roles, its two groups and their grants are in place."
         )}

      {:error, reason, message} ->
        {:error, condition(axn, "DataReady", "False", reason, message), reason, message}
    end
  end

  # D-65: what the Deployment says before this pass applies anything. A rollout of the current
  # spec that it reports stalled is recorded, and the spec that was last available is applied in
  # its place from now on, or, with none, the spec's Deployment with no replica.
  defp rollout(axn, workload) do
    case deployment(axn.conn, workload) do
      {:ok, current} ->
        next_rollout(axn, current)

      {:error, reason} ->
        {:error, axn, "DeploymentNotRead", describe(reason)}
    end
  end

  defp next_rollout(%Axn{resource: resource} = axn, current) do
    case Rollout.next(resource, current) do
      {:stalled, source} ->
        Logger.warning("Deployment #{resource["metadata"]["name"]}: its rollout stalled")
        {:ok, Axn.update_status(axn, &Rollout.stall(&1, resource)), source}

      # D-185: no rollout ran; the stall is recorded again for this generation.
      {:carried, source} ->
        {:ok, Axn.update_status(axn, &Rollout.stall(&1, resource)), source}

      {:ok, source} ->
        {:ok, axn, source}
    end
  end

  # The workload made from the spec, or from the one put back in its place. A kept spec this
  # version of the operator would not make anything from, or one that asks to be seeded where the
  # environment does not say it is ephemeral (D-98), leaves the stalled one with no replica: its
  # migration is not run again either way.
  defp source_workload(axn, workload, {:restore, spec} = source, object) do
    with {:ok, restored} <- Workload.from_deployment(Map.put(axn.resource, "spec", spec)),
         {:ok, restored} <- Target.typed(restored, object) do
      # D-135 (#902): only the hosts both specs name. One the stalled deployment dropped is refused
      # at once; one it added, only once its rollout is available. D-155 (#1250): the mappings are
      # the governance plane's, not the deployment's: those of the spec, for each entry the
      # restored one serves publicly too. D-185 (#1611): the callers are the service agreements
      # that hold now, the spec's, so one withdrawn is not admitted again by the spec put back. Its
      # calls stay its own: they are in its pod template, and the service's rule is what admits.
      {:ok,
       %{
         restored
         | egress: Enum.filter(restored.egress, &(&1 in workload.egress)),
           domains: Enum.filter(workload.domains, &public_entry?(restored, &1.entry)),
           callers: workload.callers
       }, source}
    else
      {:error, reason, message} ->
        Logger.warning(
          "The spec kept for #{axn.resource["metadata"]["name"]}: #{reason}: #{message}"
        )

        source_workload(axn, workload, :scaled_to_zero, object)
    end
  end

  # With no replica, its proxy has nothing to serve, and no host a stalled spec added is admitted
  # (D-135, #902).
  defp source_workload(_axn, workload, :scaled_to_zero, _object),
    do: {:ok, %{workload | egress: []}, :scaled_to_zero}

  defp source_workload(_axn, workload, source, _object), do: {:ok, workload, source}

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

  # D-149: the sessions on its binding end before a new spec is applied, and the keeper gets its
  # time to end their connections. D-170: a binding on a database outside the installation has
  # none, and holds no rollout.
  defp sessions_first(axn, binding, settings) do
    binding =
      if binding && Environment.outside?(settings, binding.resource), do: nil, else: binding

    # The status this pass built so far: a stall it recorded makes the restored spec no rollout.
    resource = Map.put(axn.resource, "status", axn.status || axn.resource["status"] || %{})

    case SessionsFirst.ended(axn.conn, resource, binding, DateTime.utc_now()) do
      :ok ->
        {:ok, axn}

      {:ok, recorded} ->
        {:ok, sessions_ended(axn, recorded)}

      {:wait, recorded, reason, message} ->
        {:error, sessions_ended(axn, recorded), reason, message}

      {:error, reason, message} ->
        {:error, axn, reason, message}
    end
  end

  defp sessions_ended(axn, recorded),
    do: Axn.update_status(axn, &Map.put(&1, "sessionsEnded", recorded))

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

  # The sessions on its binding end first (D-171). What it made in the environment's namespace
  # goes; what holds data in ehos-data stays (D-54), unless the spec asks it dropped, which it is
  # first (D-100). A deployment whose names are not
  # ones the operator writes had nothing made for it.
  defp remove(%Axn{resource: resource, conn: conn} = axn) do
    result =
      with :ok <- Removal.sessions_ended(conn, resource),
           {:ok, left} <- reclaimed(conn, resource),
           :ok <- removed_workload(conn, resource) do
        {:ok, left}
      end

    case result do
      {:ok, nil} ->
        release(axn)

      # D-192: the data was left on a database marked gone, which the event says.
      {:ok, left} ->
        axn |> release() |> Axn.failure_event(reason: "DataLeft", message: left)

      # #652: the hold is written to the object as well as logged, so `kubectl describe` says what
      # the removal waits for. Written here: this pass's pipeline is
      # halted (`finalize/2`), so bonny's own status step does not run after it. A hold that has
      # not changed writes the same status, which makes no event.
      {:error, reason, message} ->
        Logger.warning("Deployment #{resource["metadata"]["name"]}: #{message}")
        held = condition(axn, "Removed", "False", reason, message)
        written_hold(conn, resource, held)
    end
  end

  defp reclaimed(conn, resource) do
    case Removal.reclaimed(conn, resource) do
      :ok -> {:ok, nil}
      {:left, message} -> {:ok, message}
      {:error, _reason, _message} = error -> error
    end
  end

  defp removed_workload(conn, resource) do
    case Removal.removal(resource) do
      {:ok, workload, named} -> Removal.removed(conn, workload, named)
      :none -> :ok
    end
  end

  defp written_hold(conn, resource, held) do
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
