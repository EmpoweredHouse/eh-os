defmodule Ehos.Operator.SessionController do
  @moduledoc """
  Realises `EhosSession` objects (D-171): makes each session's role on its binding's instance,
  and ends and drops it at the session's end, when its object is deleted, when its deployment
  goes, or when its Secret is replaced (`Ehos.Operator.SessionRole`).

  A session's instance and schema are its application × environment's binding, read from that
  `EhosDeployment`, never from the session. A session whose deployment is missing, being removed
  or without a database, or whose end lies past the installation's ceiling from its creation, is
  ended without its role being made. A session whose binding is on a database the chart lists
  outside the installation is ended as `OutsideInstallation` with nothing read or written in
  `ehos-data`: EHOS opens no session there (D-170).

  It reports three conditions:

    * `RoleApplied`: `True` once CloudNativePG has applied the role as the session wants it;
    * `Ended`: `True` once the role's end (no sign-in, no group) is applied, with why it ended;
      an ended session stays ended;
    * `RoleDropped`: `True` once the role's object is gone.

  It keeps in `status.writtenSecretResourceVersion` the version of the role's Secret it created,
  written before the role's object, and in `status.secretResourceVersion` the version
  CloudNativePG first applied; another ends the session. An `EhosSession` carries the operator's
  finalizer, so one deleted before its end is ended and its role's object deleted before it goes.
  """

  use Bonny.ControllerV2

  require Logger

  alias Bonny.Axn

  alias Ehos.Operator.{
    Binding,
    Condition,
    Environment,
    Kube,
    Place,
    Session,
    SessionRole,
    Settings
  }

  alias Ehos.Operator.DeploymentController.SessionsFirst

  @finalizer "ehos.empowered.house/session"
  @outside "OutsideInstallation"
  @written "writtenSecretResourceVersion"

  step(:finalize)
  step(:handle_event)

  @doc "The finalizer every `EhosSession` carries while its role may exist."
  @spec finalizer() :: String.t()
  def finalizer, do: @finalizer

  @doc "The watch this controller is given: every `EhosSession` in EHOS's namespace."
  @spec query() :: K8s.Operation.t()
  def query,
    do:
      K8s.Client.watch("#{Ehos.Cluster.group()}/v1alpha1", "EhosSession",
        namespace: Ehos.Cluster.namespace()
      )

  @doc false
  @spec finalize(Axn.t(), keyword()) :: Axn.t()
  def finalize(%Axn{action: action, resource: %{"metadata" => metadata}} = axn, _opts)
      when action in [:add, :modify, :reconcile] and is_map_key(metadata, "deletionTimestamp") do
    if @finalizer in List.wrap(metadata["finalizers"]) do
      axn |> removed() |> Pluggable.Token.halt()
    else
      Pluggable.Token.halt(axn)
    end
  end

  def finalize(axn, _opts), do: axn

  @doc false
  @spec handle_event(Axn.t(), keyword()) :: Axn.t()
  def handle_event(%Axn{action: action} = axn, _opts)
      when action in [:add, :modify, :reconcile] do
    case hold(axn) do
      {:ok, axn} -> realised(axn)
      {:error, message} -> condition(axn, "RoleApplied", "False", "FinalizerNotAdded", message)
    end
  end

  # Gone without its finalizer: its role, if any, is ended as one whose session is gone.
  def handle_event(%Axn{action: :delete, resource: %{"metadata" => %{"name" => name}}} = axn, _o) do
    _result = SessionRole.finish(axn.conn, name, DateTime.utc_now())
    axn
  end

  def handle_event(axn, _opts), do: axn

  defp realised(%Axn{resource: resource} = axn) do
    with false <- ended?(resource),
         {:ok, session} <- Session.from_object(resource),
         :ok <- in_installation(axn.conn, session),
         {:ok, ceiling} <- ceiling(),
         :ok <- within(session, ceiling),
         :ok <- not_past(session),
         {:ok, binding} <- binding(axn.conn, session),
         :ok <- binding_in_installation(binding) do
      made(axn, session, binding)
    else
      :outside -> outside(axn)
      true -> finished(axn, nil, nil)
      {:error, message} -> finished(axn, "NotValid", message)
      {:refused, reason, message} -> finished(axn, reason, message)
      {:error, reason, message} -> condition(axn, "RoleApplied", "False", reason, message)
    end
  end

  defp made(axn, session, binding) do
    case SessionRole.realise(axn.conn, session, binding, recorded(axn.resource)) do
      {:secret_written, version} ->
        secret_recorded(axn, session, binding, version)

      {:applied, version} ->
        applied(axn, version, "The session's role signs in until its end.")

      {:changing, version, what} ->
        applied(axn, version, "The session's role signs in until its end; it waits for #{what}.")

      :ended ->
        finished(axn, "Ended", "The session's role was found ended.")

      :gone ->
        finished(axn, "RoleDeleted", "The session's role was deleted after it was applied.")

      {:replaced, message} ->
        finished(axn, "SecretReplaced", message)

      {:waits, what} ->
        condition(axn, "RoleApplied", "False", "Waiting", "The session's role waits for #{what}.")

      {:error, message} ->
        condition(axn, "RoleApplied", "False", "NotApplied", message)
    end
  end

  defp applied(axn, version, message) do
    axn
    |> Axn.update_status(&maybe_put(&1, "secretResourceVersion", version))
    |> condition("RoleApplied", "True", "Applied", message)
  end

  # D-171: the Secret's version is in the session's status before its role's object is written,
  # so the version CloudNativePG first applies is compared with the one the operator wrote. Not
  # recorded, no object is written, and the next pass writes the Secret again.
  defp secret_recorded(axn, session, binding, version) do
    axn = Axn.update_status(axn, &Map.put(&1, @written, version))
    resource = Map.put(axn.resource, "status", axn.status)

    case Kube.current().apply_status(axn.conn, resource) do
      :ok ->
        made(%{axn | resource: resource}, session, binding)

      {:error, reason} ->
        axn
        |> Axn.update_status(&Map.delete(&1, @written))
        |> condition(
          "RoleApplied",
          "False",
          "NotApplied",
          "Recording the version of the role's Secret: #{Ehos.Cluster.describe(reason)}"
        )
    end
  end

  # D-170: the chart's settings, never the deployment's spec, say the database is outside. Asked
  # before any other refusal, each of which ends the session's role in ehos-data, where an operator
  # with no instance listed may not look. A deployment that cannot be read says nothing here: the
  # binding's own refusal follows.
  defp in_installation(conn, session) do
    with %{external_resources: external} = settings when external != %{} <-
           Settings.current().environment(),
         {:ok, deployment} <- deployment(conn, session),
         {:ok, %Binding{application: application, environment: environment} = binding}
         when application == session.application and environment == session.environment <-
           Binding.from_deployment(deployment),
         true <- Environment.outside?(settings, binding.resource) do
      :outside
    else
      _in_installation_or_unknown -> :ok
    end
  end

  # The binding the session's role would be made for, asked again: the first read of its
  # deployment may have failed.
  # D-196: and its role is made only where the governance plane resolved the binding.
  defp binding_in_installation(binding) do
    case Settings.current().environment() do
      %{} = settings ->
        if Environment.outside?(settings, binding.resource),
          do: :outside,
          else: placed(binding, settings)

      nil ->
        :ok
    end
  end

  defp placed(binding, settings) do
    case Place.agrees(binding, settings) do
      :ok -> :ok
      {:error, reason, message} -> {:refused, reason, message}
    end
  end

  defp deployment(conn, session) do
    Kube.current().get(
      conn,
      "#{Ehos.Cluster.group()}/v1alpha1",
      "EhosDeployment",
      Ehos.Cluster.namespace(),
      session.application <> "-" <> session.environment
    )
  end

  # D-170: no role is made and none is looked for, so the session is ended and dropped at once,
  # and stays ended: an operator with no Role in ehos-data, where the chart lists no instance,
  # never reads there for it.
  # A session whose role was made before its resource was listed outside has it ended and
  # dropped as any other.
  defp outside(axn) do
    message =
      "The session's database is outside the installation, where EHOS opens no data session."

    if made?(axn.resource),
      do: finished(axn, @outside, message),
      else: none_made(axn, message)
  end

  defp none_made(axn, message) do
    axn
    |> condition("RoleApplied", "False", @outside, "No role is made for the session.")
    |> condition("Ended", "True", @outside, message)
    |> condition("RoleDropped", "True", @outside, "No role was made for the session.")
  end

  # An ended session's role is ended and dropped, and the session stays ended: `reason` is why,
  # the first time, and nil when it ended already.
  defp finished(axn, reason, message) do
    if condition_of(axn.resource["status"], "RoleDropped")["status"] == "True" do
      axn
    else
      axn = if reason, do: condition(axn, "Ended", "False", reason, message), else: axn
      result = SessionRole.finish(axn.conn, axn.resource["metadata"]["name"], DateTime.utc_now())
      reported(axn, result)
    end
  end

  defp reported(axn, :dropped) do
    axn
    |> ended_applied()
    |> condition("RoleDropped", "True", "Dropped", "The session's role is dropped.")
  end

  defp reported(axn, {:dropping, what}) do
    axn
    |> ended_applied()
    |> condition("RoleDropped", "False", "Dropping", "The session's role waits for #{what}.")
  end

  defp reported(axn, {:waits, what}),
    do: role_ending(axn, "The session's role is ending: it waits for #{what}.")

  defp reported(axn, {:error, message}), do: role_ending(axn, message)

  defp role_ending(axn, message) do
    axn
    |> condition("RoleApplied", "False", "Ending", message)
    |> condition("RoleDropped", "False", "Ending", message)
  end

  # The end is applied: Ended keeps the reason it was given when the session began to end.
  defp ended_applied(axn) do
    {reason, message} =
      case condition_of(axn.status || axn.resource["status"], "Ended") do
        %{"reason" => reason, "message" => message} -> {reason, message}
        _none -> {"Ended", "The session ended."}
      end

    axn
    |> condition("RoleApplied", "False", "Ended", "The session's role signs in no more.")
    |> condition("Ended", "True", reason, message)
  end

  # Ended once: a session whose end began is never made to sign in again.
  defp ended?(resource), do: condition_of(resource["status"], "Ended") != nil

  defp ceiling do
    case Settings.current().environment() do
      %{data_session_max_ttl: ceiling} ->
        {:ok, ceiling}

      nil ->
        {:error, "NotConfigured",
         "The operator was given no settings, which hold the longest a session lasts."}
    end
  end

  defp within(session, ceiling) do
    if Session.within?(session, ceiling),
      do: :ok,
      else:
        {:refused, "PastCeiling",
         "The session's end lies more than #{ceiling} seconds after it was written, past " <>
           "dataAccess.maxSessionTtl."}
  end

  defp not_past(session) do
    if DateTime.compare(DateTime.utc_now(), session.end) == :lt,
      do: :ok,
      else: {:refused, "Expired", "The session reached its end."}
  end

  # The binding its application × environment's deployment names. Missing, being removed or
  # without a database, the session is refused for good; an answer the API did not give, retried.
  defp binding(conn, session) do
    name = session.application <> "-" <> session.environment

    case Kube.current().get(
           conn,
           "#{Ehos.Cluster.group()}/v1alpha1",
           "EhosDeployment",
           Ehos.Cluster.namespace(),
           name
         ) do
      {:ok, %{"metadata" => %{"deletionTimestamp" => _at}}} ->
        {:refused, "DeploymentRemoved", "The deployment #{name} is being removed."}

      {:ok, deployment} ->
        bound_and_settled(deployment, session, name)

      {:error, :not_found} ->
        {:refused, "NoDeployment", "There is no deployment #{name}."}

      {:error, reason} ->
        {:error, "NotApplied", "Reading the deployment #{name}: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp bound_and_settled(deployment, session, name) do
    with {:ok, binding} <- bound(deployment, session, name),
         :ok <- not_rolling_out(deployment, name),
         do: {:ok, binding}
  end

  # D-149: no session while a deployment rolls out there; it ends the open ones first, and a new
  # one waits for the rollout.
  defp not_rolling_out(deployment, name) do
    if SessionsFirst.rolling_out?(deployment),
      do:
        {:refused, "DeploymentRollingOut",
         "A deployment of #{name} rolls out; try again once it is done."},
      else: :ok
  end

  # The deployment found by name is the session's application × environment's: `a` in `b-c` and
  # `a-b` in `c` share the name.
  defp bound(deployment, session, name) do
    case Binding.from_deployment(deployment) do
      {:ok, %Binding{application: application, environment: environment} = binding}
      when application == session.application and environment == session.environment ->
        {:ok, binding}

      {:ok, _other} ->
        {:refused, "NoDeployment", "The deployment #{name} is another application's."}

      :none ->
        {:refused, "NoDatabase", "The deployment #{name} has no database."}

      {:error, message} ->
        {:refused, "NoDatabase", message}
    end
  end

  # What the status keeps of the role (`t:Ehos.Operator.SessionRole.recorded/0`): the version
  # CloudNativePG first applied, or that it applied the role with none reported; and the version
  # of the Secret the operator wrote.
  defp recorded(resource) do
    applied = condition_of(resource["status"], "RoleApplied")

    %{
      applied:
        cond do
          version = get_in(resource, ["status", "secretResourceVersion"]) -> version
          applied && applied["status"] == "True" -> :applied
          true -> nil
        end,
      written: get_in(resource, ["status", @written])
    }
  end

  # Something was written in ehos-data for the session: its Secret, and maybe its role.
  defp made?(resource) do
    recorded = recorded(resource)
    recorded.applied != nil or recorded.written != nil
  end

  defp hold(%Axn{resource: resource} = axn) do
    finalizers = List.wrap(resource["metadata"]["finalizers"])

    if @finalizer in finalizers do
      {:ok, axn}
    else
      case Kube.current().put_finalizers(axn.conn, resource, [@finalizer | finalizers]) do
        :ok -> {:ok, put_in(axn.resource["metadata"]["finalizers"], [@finalizer | finalizers])}
        {:error, reason} -> {:error, Ehos.Cluster.describe(reason)}
      end
    end
  end

  # Deleted: the role is ended and its object deleted before the finalizer goes. One whose object
  # stays being deleted, because it owns something, does not hold it: the keeper drops it.
  defp removed(%Axn{resource: resource, conn: conn} = axn) do
    name = resource["metadata"]["name"]

    if outside_ended?(resource) or (not made?(resource) and outside_now?(conn, resource)),
      do: released(axn),
      else: role_removed(axn, conn, name)
  end

  # Ended as outside, and its role dropped, or never made: a role an instance applied before is
  # held to its end as any other's.
  defp outside_ended?(resource) do
    status = resource["status"]

    condition_of(status, "Ended")["reason"] == @outside and
      condition_of(status, "RoleDropped")["status"] == "True"
  end

  defp outside_now?(conn, resource) do
    case Session.from_object(resource) do
      {:ok, session} -> in_installation(conn, session) == :outside
      {:error, _message} -> false
    end
  end

  defp role_removed(axn, conn, name) do
    case SessionRole.finish(conn, name, DateTime.utc_now()) do
      :dropped -> released(axn)
      {:dropping, _what} -> released(axn)
      {:waits, what} -> held(axn, name, "The session's role is ending: it waits for #{what}.")
      {:error, message} -> held(axn, name, message)
    end
  end

  defp held(axn, name, message) do
    Logger.info("Session #{name}: removing: #{message}")
    axn |> role_ending(message) |> written_hold()
  end

  defp released(%Axn{resource: resource} = axn) do
    finalizers = List.delete(List.wrap(resource["metadata"]["finalizers"]), @finalizer)

    case Kube.current().put_finalizers(axn.conn, resource, finalizers) do
      result when result in [:ok, {:error, :not_found}] ->
        axn

      {:error, reason} ->
        Logger.warning(
          "Cannot remove the finalizer of the session #{resource["metadata"]["name"]}: " <>
            Ehos.Cluster.describe(reason)
        )

        axn
    end
  end

  # The pipeline is halted (`finalize/2`), so bonny's status step does not run after it.
  defp written_hold(%Axn{resource: resource} = axn) do
    case Kube.current().apply_status(axn.conn, put_in(resource["status"], axn.status)) do
      :ok ->
        axn

      {:error, reason} ->
        Logger.warning(
          "Writing the session #{resource["metadata"]["name"]}'s status: " <>
            Ehos.Cluster.describe(reason)
        )

        axn
    end
  end

  defp condition_of(status, type),
    do: Enum.find((status || %{})["conditions"] || [], &(&1["type"] == type))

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

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)
end
