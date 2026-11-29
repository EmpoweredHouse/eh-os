defmodule Ehos.Operator.SessionRole do
  @moduledoc """
  Makes and ends a person's database session's role on its instance (D-171), through
  CloudNativePG: `Ehos.Operator.SessionController` calls it for each `EhosSession`,
  `Ehos.Operator.SessionRoleController` for a session's role whose `EhosSession` is gone, and a
  removal of a deployment for each session on its binding's schema.

  Each call takes the next step and says where the role stands:

    * `realise/4` writes the Secret and answers its version, which its caller records, then the
      `DatabaseRole` (`Ehos.Operator.Session`), and says when CloudNativePG has applied it. Where
      CloudNativePG says the instance could not read the Secret, it touches the object, at most 3
      times, so CloudNativePG reconciles it again rather than after its 30-second interval. While
      the role lives, it moves its `validUntil` earlier with the session's end.
    * `finish/3` changes the object to its end, waits for CloudNativePG to apply it, then deletes
      the object and after it the Secret, so CloudNativePG drops the role.

  The operator cannot read a Secret in `ehos-data`. It keeps the version the API server gave the
  Secret it created, and CloudNativePG says which version it applied, so a Secret replaced after
  the operator wrote it is seen there, and ends the session.
  """

  require Logger

  alias Ehos.Operator.{Binding, Environment, Kube, Session}

  @data Binding.data_namespace()
  @cnpg "postgresql.cnpg.io/v1"
  @touches 3

  @typedoc """
  What the session's status keeps of its role (`realise/4`): `applied`, the version of its Secret
  CloudNativePG first applied, `:applied` when it applied the role with none reported, or nil
  before it ever applied it; and `written`, the version of the Secret the operator created, or nil
  before the operator created one it recorded.
  """
  @type recorded :: %{applied: String.t() | :applied | nil, written: String.t() | nil}

  @typedoc """
  Where a session's role stands after `realise/4`: its Secret written, with its version, which the
  caller records before it calls again; applied, with the version of its Secret CloudNativePG
  applied; applied, and changing to the session's earlier end; already in its ended shape, or
  gone after it was applied, each never made to sign in again; its Secret replaced since the
  operator wrote it; or waiting.
  """
  @type realised ::
          {:secret_written, String.t()}
          | {:applied, String.t() | nil}
          | {:changing, String.t() | nil, String.t()}
          | :ended
          | :gone
          | {:replaced, String.t()}
          | {:waits, String.t()}
          | {:error, String.t()}

  @typedoc """
  Where a session's role stands after `finish/3`: its object gone; its end applied and its object
  being deleted, with what CloudNativePG says while it is not dropped; or waiting.
  """
  @type finished ::
          :dropped | {:dropping, String.t()} | {:waits, String.t()} | {:error, String.t()}

  @doc """
  Takes the next step to make `session`'s role on `binding`'s instance, from what the session's
  status keeps of it (`t:recorded/0`). The Secret comes first, so the object never names one that
  is not there, and its version is recorded before the object is written, so a Secret replaced in
  between is seen once CloudNativePG applies the role.
  """
  @spec realise(K8s.Conn.t(), Session.t(), Binding.t(), recorded()) :: realised()
  def realise(conn, session, binding, recorded) do
    case role_object(conn, session.name) do
      # Applied once and gone since, by someone's deletion: never made again.
      {:ok, nil} when recorded.applied != nil -> :gone
      {:ok, nil} when recorded.written != nil -> role_created(conn, session, binding)
      {:ok, nil} -> secret_written(conn, session, binding)
      {:ok, role} -> standing(conn, role, session, recorded)
      {:error, message} -> {:error, message}
    end
  end

  defp role_created(conn, session, binding) do
    case Kube.current().create(conn, Session.database_role(session, binding)) do
      result when result in [:ok, {:error, :already_exists}] ->
        {:waits, "CloudNativePG to apply the role"}

      {:error, reason} ->
        {:error, "writing the role's DatabaseRole: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  # Only before the role's object exists and its Secret's version is recorded. One left by a pass
  # that stopped before it recorded the version, which the operator cannot read, is written again,
  # so the Secret holds this session's verifier at a version the operator knows.
  defp secret_written(conn, session, binding) do
    secret = Session.secret(session, binding)

    case Kube.current().create_returning(conn, secret) do
      {:ok, created} -> version(created)
      {:error, :already_exists} -> secret_written_again(conn, session, secret)
      {:error, reason} -> {:error, "writing the role's Secret: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp secret_written_again(conn, session, secret) do
    with :ok <- secret_deleted(conn, session.name), do: secret_created_again(conn, secret)
  end

  defp secret_created_again(conn, secret) do
    case Kube.current().create_returning(conn, secret) do
      {:ok, created} ->
        version(created)

      {:error, reason} ->
        {:error, "writing the role's Secret again: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp version(%{"metadata" => %{"resourceVersion" => version}})
       when is_binary(version) and version != "",
       do: {:secret_written, version}

  defp version(_created),
    do: {:error, "writing the role's Secret: the API server answered no resourceVersion"}

  defp standing(_conn, %{"metadata" => %{"deletionTimestamp" => _at}}, _session, _recorded),
    do: {:waits, "CloudNativePG to drop an earlier role of this name"}

  defp standing(conn, role, session, recorded) do
    cond do
      Session.ended?(role) ->
        :ended

      Session.applied?(role) ->
        applied(conn, role, session, recorded)

      # Applied before: CloudNativePG applies a change to it, such as an earlier end.
      recorded.applied != nil ->
        {:changing, nil, "CloudNativePG to apply its change#{refusal(role)}"}

      Session.secret_unread?(role) ->
        touched(conn, role)

      true ->
        {:waits, "CloudNativePG to apply the role#{refusal(role)}"}
    end
  end

  defp applied(conn, role, session, recorded) do
    version = get_in(role, ["status", "secretResourceVersion"])
    expected = expected(recorded)

    # CloudNativePG 1.30.1 reports the version it read for a role with a Secret: none reported,
    # where one is expected, is not the one expected.
    if expected in [nil, version],
      do: end_moved(conn, role, session, version),
      else:
        {:replaced,
         "The role's Secret is not the one the operator wrote or CloudNativePG first applied " <>
           "(version #{expected}, now #{version}); the session is ended."}
  end

  # The version CloudNativePG first applied; else the one the operator wrote; none for a role
  # written before the operator recorded one.
  defp expected(%{applied: version}) when is_binary(version), do: version
  defp expected(%{written: written}), do: written

  # D-171: a session's end only moves earlier. The role follows it while it lives, so it signs in
  # no later than the session's end with the operator stopped after this pass.
  defp end_moved(conn, role, session, version) do
    case Session.moved_end(role, session) do
      nil -> {:applied, version}
      changes -> end_merged(conn, role, changes, version)
    end
  end

  defp end_merged(conn, role, changes, version) do
    case Kube.current().merge(conn, role, changes) do
      :ok ->
        {:changing, version, "CloudNativePG to apply the session's earlier end"}

      # The role still signs in as it was applied; the next pass moves its end.
      {:error, reason} ->
        {:changing, version,
         "the operator to move its end, which failed: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  # D-171: the instance read the role before CloudNativePG let it read the Secret, and waits its
  # reconciliation interval. A change to the object has CloudNativePG reconcile it now.
  defp touched(conn, role) do
    count = touches(role)

    if count < @touches do
      changes = %{
        "metadata" => %{"annotations" => %{Session.touched_annotation() => "#{count + 1}"}}
      }

      case Kube.current().merge(conn, role, changes) do
        :ok ->
          {:waits, "CloudNativePG to read the role's Secret (touched #{count + 1} times)"}

        {:error, reason} ->
          {:error, "touching the role's DatabaseRole: #{Ehos.Cluster.describe(reason)}"}
      end
    else
      {:waits, "CloudNativePG to read the role's Secret#{refusal(role)}"}
    end
  end

  defp touches(role) do
    case Integer.parse(
           get_in(role, ["metadata", "annotations", Session.touched_annotation()]) || ""
         ) do
      {count, ""} -> count
      _none -> 0
    end
  end

  @doc """
  Takes the next step to end the role of the session named `name` at `now` and drop it: its
  sign-in and its group first, then its object, then its Secret.
  """
  @spec finish(K8s.Conn.t(), String.t(), DateTime.t()) :: finished()
  def finish(conn, name, now) do
    case role_object(conn, name) do
      {:ok, nil} -> dropped(conn, name)
      {:ok, role} -> ending(conn, role, now)
      {:error, message} -> {:error, message}
    end
  end

  defp dropped(conn, name) do
    with :ok <- secret_deleted(conn, name), do: :dropped
  end

  defp ending(conn, %{"metadata" => %{"name" => name, "deletionTimestamp" => _at}} = role, _now) do
    with :ok <- secret_deleted(conn, name),
         do: {:dropping, "CloudNativePG to drop the role#{refusal(role)}"}
  end

  defp ending(conn, role, now) do
    cond do
      not Session.ended?(role) ->
        end_written(conn, role, now)

      not Session.applied?(role) ->
        {:waits, "CloudNativePG to apply the role's end#{refusal(role)}"}

      true ->
        object_deleted(conn, role)
    end
  end

  defp end_written(conn, role, now) do
    case Kube.current().merge(conn, role, Session.ending(role, now)) do
      :ok -> {:waits, "CloudNativePG to apply the role's end"}
      {:error, reason} -> {:error, "ending the role: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp object_deleted(conn, %{"metadata" => %{"name" => name}}) do
    with :ok <- deleted(conn, @cnpg, "DatabaseRole", name),
         :ok <- secret_deleted(conn, name),
         do: {:dropping, "CloudNativePG to drop the role"}
  end

  defp secret_deleted(conn, name), do: deleted(conn, "v1", "Secret", Session.secret_name(name))

  defp deleted(conn, api_version, kind, name) do
    case Kube.current().delete(conn, api_version, kind, @data, name) do
      result when result in [:ok, {:error, :not_found}] -> :ok
      {:error, reason} -> {:error, "deleting #{kind} #{name}: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  @doc """
  Ends each session's role on `schema` at `now`, for a removal of its deployment: `:ok` once each
  one's end is applied and its object deleted, or `{:error, reason, message}` naming the first
  that is not. A role whose object stays being deleted, because it owns something, does not hold
  the removal: it is logged, and the keeper drops it (D-171).
  """
  @spec ended_on_schema(K8s.Conn.t(), String.t(), DateTime.t()) ::
          :ok | {:error, String.t(), String.t()}
  def ended_on_schema(conn, schema, now) do
    case session_roles(conn, %{Ehos.Cluster.schema_label() => schema}) do
      {:ok, roles} -> each_ended(conn, roles, now)
      {:error, message} -> {:error, "SessionsNotEnded", message}
    end
  end

  defp each_ended(conn, roles, now) do
    Enum.reduce_while(roles, :ok, fn %{"metadata" => %{"name" => name}}, :ok ->
      case finish(conn, name, now) do
        :dropped ->
          {:cont, :ok}

        {:dropping, what} ->
          Logger.info("The session #{name}'s role is ended, and waits for #{what} (D-171).")
          {:cont, :ok}

        {:waits, what} ->
          {:halt,
           {:error, "SessionsEnding", "The session #{name} is ending: it waits for #{what}."}}

        {:error, message} ->
          {:halt, {:error, "SessionsNotEnded", "Ending the session #{name}: #{message}"}}
      end
    end)
  end

  @doc """
  The sessions' `DatabaseRole`s in `ehos-data` that carry the operator's label and `labels`, each
  with the session's label: those whose `EhosSession` is gone are found among them.
  """
  @spec session_roles(K8s.Conn.t(), map()) :: {:ok, [map()]} | {:error, String.t()}
  def session_roles(conn, labels \\ %{}) do
    {managed_by, operator} = Environment.managed_by()

    case Kube.current().list(
           conn,
           @cnpg,
           "DatabaseRole",
           @data,
           Map.put(labels, managed_by, operator)
         ) do
      {:ok, roles} ->
        {:ok,
         Enum.filter(
           roles,
           &is_binary(get_in(&1, ["metadata", "labels", Session.session_label()]))
         )}

      {:error, reason} ->
        {:error, "listing sessions' DatabaseRoles: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp role_object(conn, name) do
    case Kube.current().get(conn, @cnpg, "DatabaseRole", @data, name) do
      {:ok, role} -> {:ok, role}
      {:error, :not_found} -> {:ok, nil}
      {:error, reason} -> {:error, "reading #{name}: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  # CloudNativePG's own words where it has not applied or dropped the role.
  defp refusal(%{"status" => %{"message" => message}}) when is_binary(message) and message != "",
    do: ", which says: #{message}"

  defp refusal(_role), do: ""
end
