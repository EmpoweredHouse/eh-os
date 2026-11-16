defmodule Ehos.Operator.DeploymentController.SessionsFirst do
  @moduledoc """
  Ends the database sessions on a deployment's binding before its new spec is applied (D-149): a
  migration or a workload that changes the schema at boot never meets a session's lock.

  While a spec rolls out, every session's role on the binding's schema loses its sign-in and its
  group and is dropped (`Ehos.Operator.SessionRole.ended_on_schema/3`), whatever its session
  says, so one written after the governance plane ended the open ones is ended too. The spec is
  applied once that is done and the keeper has had 15 seconds, three of its sweeps, to end the
  roles' open connections, and the roles are listed once more: one made since is ended too. The
  status keeps, as `sessionsEnded`, the deployment this was done for and when. A later pass of
  the same rollout does not hold it again, and `Ehos.Operator.SessionController` refuses a
  session while the rollout runs. The wait is at least 15 seconds: the next pass comes with the
  operator's periodic reconciliation.

  What it does not hold: a role made in the moment between a pass that found none on the schema
  and that pass's apply, for a session the controller let through just before the spec changed.
  The controller ends it at its next pass, and the keeper its connections.
  """

  alias Ehos.Operator.{Binding, Rollout, SessionRole}

  # The keeper sweeps every 5 seconds, each connection waited on 3 seconds at most
  # (Ehos.Keeper.Settings): three sweeps.
  @keeper_seconds 15

  @typedoc "What the step answers: go on, go on and record, or wait and record."
  @type outcome ::
          :ok
          | {:ok, recorded :: map()}
          | {:wait, recorded :: map(), reason :: String.t(), message :: String.t()}
          | {:error, reason :: String.t(), message :: String.t()}

  @doc "How long the keeper is given, in seconds, after the sessions' ends are applied."
  @spec keeper_seconds() :: pos_integer()
  def keeper_seconds, do: @keeper_seconds

  @doc """
  Whether `resource`, an `EhosDeployment`, rolls out a decision that has not been available yet:
  its spec is the one applied, and the last available spec was another deployment's. The
  governance plane writes the spec of the deployment in force again without a new decision, its
  domains or its callers, which is no rollout of this kind: the decision is its `deployment`, or
  the whole spec where it names none.
  """
  @spec rolling_out?(map()) :: boolean()
  def rolling_out?(resource) do
    match?({:spec, _spec}, Rollout.source(resource)) and
      decision(get_in(resource, ["status", "lastAvailable"])) != decision(resource["spec"])
  end

  defp decision(%{"deployment" => deployment}) when is_binary(deployment), do: deployment
  defp decision(spec), do: spec

  @doc """
  What a pass of `resource`, whose binding is `binding` (nil with no database), does about the
  sessions on it at `now`.
  """
  @spec ended(K8s.Conn.t(), map(), Binding.t() | nil, DateTime.t()) :: outcome()
  def ended(_conn, _resource, nil, _now), do: :ok

  def ended(conn, resource, %Binding{schema: schema}, now) do
    key = hold_key(resource)
    held = get_in(resource, ["status", "sessionsEnded"]) || %{}

    cond do
      not rolling_out?(resource) -> :ok
      held["deployment"] == key -> given_time(conn, schema, key, held, now)
      true -> ended_now(conn, schema, key, now)
    end
  end

  # The decision the hold is for: its deployment, or the spec's generation where it names none.
  defp hold_key(resource) do
    case get_in(resource, ["spec", "deployment"]) do
      deployment when is_binary(deployment) -> deployment
      _none -> "generation-#{get_in(resource, ["metadata", "generation"])}"
    end
  end

  # Once the keeper has had its time, the roles are listed once more: one made since they were
  # ended, as by a session opened just before the spec was written, is ended too.
  defp given_time(conn, schema, key, held, now) do
    if keeper_had_time?(held, now),
      do: listed_again(conn, schema, key, now),
      else: {:error, "SessionsEnding", keeper_message()}
  end

  defp keeper_had_time?(%{"at" => at}, now) do
    case DateTime.from_iso8601(at) do
      {:ok, at, _offset} -> DateTime.diff(now, at, :millisecond) >= @keeper_seconds * 1_000
      {:error, _reason} -> true
    end
  end

  defp keeper_had_time?(_held, _now), do: true

  defp ended_now(conn, schema, key, now) do
    case SessionRole.session_roles(conn, %{Ehos.Cluster.schema_label() => schema}) do
      {:ok, roles} -> live_ended(conn, schema, key, now, roles)
      {:error, message} -> {:error, "SessionsNotEnded", message}
    end
  end

  # With no role left to end, the status stays as it is: an unchanged input, an unchanged status.
  defp listed_again(conn, schema, key, now) do
    case ended_now(conn, schema, key, now) do
      {:ok, _recorded} -> :ok
      other -> other
    end
  end

  # A role being deleted had its end applied already: CloudNativePG drops it when it can, which
  # holds nothing here, as it holds no removal, once the keeper has had its time from the latest
  # such deletion. A role still live is ended first.
  defp live_ended(conn, schema, key, now, roles) do
    case Enum.split_with(roles, &deleted_at/1) do
      {deleting, []} -> keeper_since(key, now, latest(deleting))
      {_deleting, _live} -> all_ended(SessionRole.ended_on_schema(conn, schema, now), key)
    end
  end

  defp keeper_since(key, now, nil),
    do: {:ok, recorded(key, DateTime.add(now, -@keeper_seconds, :second))}

  defp keeper_since(key, now, deleted) do
    if DateTime.diff(now, deleted, :millisecond) >= @keeper_seconds * 1_000,
      do: {:ok, recorded(key, deleted)},
      else: {:wait, recorded(key, deleted), "SessionsEnding", keeper_message()}
  end

  defp latest([]), do: nil
  defp latest(roles), do: roles |> Enum.map(&deleted_at/1) |> Enum.max(DateTime)

  defp deleted_at(role) do
    with at when is_binary(at) <- get_in(role, ["metadata", "deletionTimestamp"]),
         {:ok, at, _offset} <- DateTime.from_iso8601(at) do
      at
    else
      _not_deleted -> nil
    end
  end

  # From when the ends were seen applied and the objects deleted, not from when the pass began.
  defp all_ended(:ok, deployment),
    do: {:wait, recorded(deployment, DateTime.utc_now()), "SessionsEnding", keeper_message()}

  defp all_ended({:error, reason, message}, _deployment), do: {:error, reason, message}

  defp recorded(deployment, at),
    do: %{
      "deployment" => deployment,
      "at" => DateTime.to_iso8601(at)
    }

  defp keeper_message,
    do:
      "The database sessions on its binding are ended; the rollout waits #{@keeper_seconds} s " <>
        "for the keeper to end their connections."
end
