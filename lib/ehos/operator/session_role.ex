defmodule Ehos.Operator.SessionRole do
  @moduledoc """
  Makes and ends a person's database session's role on its instance (D-171), through
  CloudNativePG: `Ehos.Operator.SessionController` calls it for each `EhosSession`,
  `Ehos.Operator.SessionRoleController` for a session's role whose `EhosSession` is gone, and a
  removal of a deployment for each session on its binding's schema.

  Each call takes the next step and says where the role stands:

    * `realise/4` writes the Secret, then the `DatabaseRole` (`Ehos.Operator.Session`), and says
      when CloudNativePG has applied it. Where CloudNativePG says the instance could not read the
      Secret, it touches the object, at most 3 times, so CloudNativePG reconciles it again rather
      than after its 30-second interval.
    * `finish/3` changes the object to its end, waits for CloudNativePG to apply it, then deletes
      the object and after it the Secret, so CloudNativePG drops the role.

  The operator cannot read a Secret in `ehos-data`. CloudNativePG says which version of it it
  applied, so a Secret replaced while the session lives is seen there, and ends the session.
  """

  require Logger

  alias Ehos.Operator.{Binding, Environment, Kube, Session}

  @data Binding.data_namespace()
  @cnpg "postgresql.cnpg.io/v1"
  @touches 3

  @typedoc """
  Where a session's role stands after `realise/4`: applied, with the version of its Secret
  CloudNativePG applied; already in its ended shape, or gone after it was applied, each never made
  to sign in again; its
  Secret replaced since CloudNativePG first applied it; or waiting.
  """
  @type realised ::
          {:applied, String.t() | nil}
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
  Takes the next step to make `session`'s role on `binding`'s instance: `recorded` is the version
  of its Secret CloudNativePG first applied, as the session's status keeps it, `:applied` when the
  role was applied with no version reported, or `nil` before it was ever applied.
  """
  @spec realise(K8s.Conn.t(), Session.t(), Binding.t(), String.t() | :applied | nil) :: realised()
  def realise(conn, session, binding, recorded) do
    case role_object(conn, session.name) do
      # Applied once and gone since, by someone's deletion: never made again.
      {:ok, nil} when recorded != nil -> :gone
      {:ok, nil} -> written(conn, session, binding)
      {:ok, role} -> standing(conn, role, recorded)
      {:error, message} -> {:error, message}
    end
  end

  # The Secret first, so the object never names one that is not there.
  defp written(conn, session, binding) do
    with :ok <- secret_written(conn, session, binding), do: role_created(conn, session, binding)
  end

  defp role_created(conn, session, binding) do
    case Kube.current().create(conn, Session.database_role(session, binding)) do
      result when result in [:ok, {:error, :already_exists}] ->
        {:waits, "CloudNativePG to apply the role"}

      {:error, reason} ->
        {:error, "writing the role's DatabaseRole: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  # Only before the role's object exists. One left by a pass that stopped after it, which the
  # operator cannot read, is written again, so the Secret holds this session's verifier.
  defp secret_written(conn, session, binding) do
    secret = Session.secret(session, binding)

    case Kube.current().create(conn, secret) do
      :ok -> :ok
      {:error, :already_exists} -> secret_written_again(conn, session, secret)
      {:error, reason} -> {:error, "writing the role's Secret: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp secret_written_again(conn, session, secret) do
    with :ok <- secret_deleted(conn, session.name), do: secret_created_again(conn, secret)
  end

  defp secret_created_again(conn, secret) do
    case Kube.current().create(conn, secret) do
      :ok ->
        :ok

      {:error, reason} ->
        {:error, "writing the role's Secret again: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp standing(_conn, %{"metadata" => %{"deletionTimestamp" => _at}}, _recorded),
    do: {:waits, "CloudNativePG to drop an earlier role of this name"}

  defp standing(conn, role, recorded) do
    cond do
      Session.ended?(role) -> :ended
      Session.applied?(role) -> applied(role, recorded)
      Session.secret_unread?(role) -> touched(conn, role)
      true -> {:waits, "CloudNativePG to apply the role#{refusal(role)}"}
    end
  end

  defp applied(role, recorded) do
    version = get_in(role, ["status", "secretResourceVersion"])

    if recorded in [nil, :applied, version],
      do: {:applied, version},
      else:
        {:replaced,
         "The role's Secret changed after CloudNativePG first applied it (version " <>
           "#{recorded}, now #{version}); the session is ended."}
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
