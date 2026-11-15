defmodule Ehos.Operator.DeploymentController.SessionsFirst do
  @moduledoc """
  Ends the database sessions on a deployment's binding before its new spec is applied (D-149): a
  migration or a workload that changes the schema at boot never meets a session's lock.

  While a spec rolls out, every session's role on the binding's schema loses its sign-in and its
  group and is dropped (`Ehos.Operator.SessionRole.ended_on_schema/3`), whatever its session
  says, so one written after the governance plane ended the open ones is ended too. The spec is
  applied once that is done and the keeper has had 15 seconds, three of its sweeps, to end the
  roles' open connections. The status keeps, as `sessionsEnded`, the deployment this was done for
  and when, so a later pass of the same rollout neither holds it again nor ends a session opened
  after it, which `Ehos.Operator.SessionController` refuses while the rollout runs.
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
  Whether `resource`, an `EhosDeployment`, rolls out a spec that has not been available yet: its
  spec is the one applied, and not the last available.
  """
  @spec rolling_out?(map()) :: boolean()
  def rolling_out?(resource) do
    match?({:spec, _spec}, Rollout.source(resource)) and
      get_in(resource, ["status", "lastAvailable"]) != resource["spec"]
  end

  @doc """
  What a pass of `resource`, whose binding is `binding` (nil with no database), does about the
  sessions on it at `now`.
  """
  @spec ended(K8s.Conn.t(), map(), Binding.t() | nil, DateTime.t()) :: outcome()
  def ended(_conn, _resource, nil, _now), do: :ok

  def ended(conn, resource, %Binding{schema: schema}, now) do
    deployment = get_in(resource, ["spec", "deployment"])
    held = get_in(resource, ["status", "sessionsEnded"]) || %{}

    cond do
      not rolling_out?(resource) -> :ok
      is_binary(deployment) and held["deployment"] == deployment -> given_time(held, now)
      true -> ended_now(conn, schema, deployment, now)
    end
  end

  defp given_time(%{"at" => at}, now) do
    case DateTime.from_iso8601(at) do
      {:ok, at, _offset} ->
        if DateTime.diff(now, at) >= @keeper_seconds,
          do: :ok,
          else: {:error, "SessionsEnding", keeper_message()}

      {:error, _reason} ->
        :ok
    end
  end

  defp ended_now(conn, schema, deployment, now) do
    case SessionRole.session_roles(conn, %{Ehos.Cluster.schema_label() => schema}) do
      {:ok, []} ->
        {:ok, recorded(deployment, DateTime.add(now, -@keeper_seconds, :second))}

      {:ok, _roles} ->
        all_ended(SessionRole.ended_on_schema(conn, schema, now), deployment, now)

      {:error, message} ->
        {:error, "SessionsNotEnded", message}
    end
  end

  defp all_ended(:ok, deployment, now),
    do: {:wait, recorded(deployment, now), "SessionsEnding", keeper_message()}

  defp all_ended({:error, reason, message}, _deployment, _now), do: {:error, reason, message}

  defp recorded(deployment, at),
    do: %{
      "deployment" => deployment,
      "at" => at |> DateTime.truncate(:second) |> DateTime.to_iso8601()
    }

  defp keeper_message,
    do:
      "The database sessions on its binding are ended; the rollout waits #{@keeper_seconds} s " <>
        "for the keeper to end their connections."
end
