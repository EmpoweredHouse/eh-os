defmodule Ehos.Operator.DeploymentController.Sessions do
  @moduledoc """
  OpenBao's side of people's database sessions on a deployment's binding (D-116, D-167), which
  `Ehos.Operator.DeploymentController` reports as `SessionsReady`: the instance's managing role's
  password kept in OpenBao before the role is made, OpenBao's connection to the instance written
  from it, the binding's two roles a credential is issued on, and, when the deployment is deleted,
  the end of every session on its binding.
  """

  require Logger

  import Ehos.Operator.DeploymentController.Objects, only: [each: 2]

  alias Ehos.Cluster.{SecretStore, SessionStore}
  alias Ehos.Operator.{Binding, Environment}
  alias Ehos.Operator.DeploymentController.{Objects, Removal}

  # How often a pass looks again at OpenBao's connection to an instance and a binding's roles
  # there, when what it would write has not changed, and how long it waits after a failure.
  @recheck_seconds 600
  @retry_seconds 60
  # Where the installation's administrator reads the steps an upgraded installation needs.
  @guide ~s|the installation guide's "Give OpenBao what database sessions need"|

  @typedoc "What a pass keeps in the deployment's `status.sessions`."
  @type status :: %{optional(String.t()) => String.t()}

  @typedoc "Who kept the password: this pass, an earlier one, or nobody, OpenBao keeping none."
  @type kept :: :now | :before | :none

  @doc """
  The password of `binding`'s instance's managing role, kept in OpenBao before the role's Secret
  is created, and read back: whichever pass kept it first, every pass writes the Secret with it, and
  OpenBao's connection is written from it later, so a pass stopped between the two loses nothing.
  Without OpenBao, no session is offered, and the Secret alone holds it. An OpenBao that refuses,
  whose administrator has not given it the operator's store yet, leaves it to the Secret alone too,
  which the administrator copies it from.
  """
  @spec password(Binding.t()) :: {:ok, String.t(), kept()} | Objects.error()
  def password(binding) do
    password = Binding.new_password()

    with true <- SessionStore.enabled?(),
         {:ok, session} <- SecretStore.current().session(),
         {:ok, kept} <- SessionStore.current().keep_password(session, binding.resource, password) do
      {:ok, kept, if(kept == password, do: :now, else: :before)}
    else
      false ->
        {:ok, password, :none}

      {:error, :refused} ->
        Logger.warning(
          "OpenBao refuses to keep the password of ehos_sessions on #{binding.resource}: " <>
            "the Secret alone holds it, until the installation's administrator copies it (D-167)."
        )

        {:ok, password, :none}

      {:error, :unavailable} ->
        {:error, "SessionsUnavailable",
         "OpenBao does not answer: the role ehos_sessions on #{binding.resource} is made once " <>
           "OpenBao keeps its password (D-167)."}
    end
  end

  @doc """
  OpenBao's connection to `binding`'s instance and the binding's two roles there, once its data is
  in place. `sessions` is what the deployment's status keeps of an earlier pass. A pass writes them
  when what they are written from changed, the connection from the kept password; otherwise it
  looks again every ten minutes, and writes the connection again if OpenBao has lost it. A pass
  that failed is tried again after a minute, not at each pass, so a step the installation's
  administrator has not taken yet costs OpenBao one login a minute per deployment.

  It answers `:unchanged` while it waits, `{:ok, status}` once OpenBao holds both, and
  `{:error, reason, message, status}` otherwise; `status` is nil where there is nothing to keep.
  """
  @spec offered(Binding.t(), Environment.t(), status()) ::
          :unchanged
          | {:ok, status()}
          | {:error, String.t(), String.t(), status() | nil}
  def offered(binding, settings, sessions) do
    digest = Binding.sessions_digest(binding, settings.data_session_max_ttl)

    cond do
      not SessionStore.enabled?() ->
        {:error, "NoOpenBao",
         "The installation runs no OpenBao, so no database session is offered.", nil}

      waiting?(sessions, digest) ->
        :unchanged

      true ->
        case written(binding, settings, sessions["roles"] == digest) do
          :ok ->
            {:ok, %{"roles" => digest, "checked" => now()}}

          {:error, reason, message} ->
            {:error, reason, message, Map.put(sessions, "failed", now())}
        end
    end
  end

  @doc """
  Ends every session on a deleted deployment's binding (#652), before anything else goes, and
  holds while OpenBao does not answer. Each OpenBao role is removed first, so no credential is
  issued on it any more, then every credential issued on it revoked: OpenBao ends their
  connections and drops their roles, with the statements each lease carries, and tries again by
  itself when one fails, as when it has lost its connection to the instance. A schema another
  deployment still names keeps its sessions. An OpenBao that refuses the operator both, whose
  administrator has not given it the operator's policy yet, holds no role the operator wrote,
  unless the deployment's status says a pass wrote them: then the removal waits too.
  """
  @spec ended(K8s.Conn.t(), map()) :: Objects.result()
  def ended(conn, resource) do
    with {:ok, binding} <- Binding.from_deployment(resource),
         true <- SessionStore.enabled?(),
         :ok <- Removal.schema_not_shared(conn, binding, resource),
         {:ok, session} <- logged_in() do
      written? = is_binary(get_in(resource, ["status", "sessions", "roles"]))

      each(
        [:read, :write],
        &revoked(session, Binding.session_role_name(binding, &1), written?)
      )
    else
      {:error, "SchemaShared", _message} -> :ok
      {:error, "SessionsUnavailable", message} -> {:error, "SessionsNotEnded", message}
      {:error, "NotReclaimed", message} -> {:error, "SessionsNotEnded", message}
      {:error, reason, message} when is_binary(reason) -> {:error, reason, message}
      _no_sessions -> :ok
    end
  end

  defp waiting?(%{"failed" => at}, _digest), do: within?(at, @retry_seconds)
  defp waiting?(%{"roles" => digest, "checked" => at}, digest), do: within?(at, @recheck_seconds)
  defp waiting?(_sessions, _digest), do: false

  defp within?(at, seconds) when is_binary(at) do
    case DateTime.from_iso8601(at) do
      {:ok, time, _offset} -> DateTime.diff(DateTime.utc_now(), time) in 0..(seconds - 1)
      _not_a_time -> false
    end
  end

  defp within?(_at, _seconds), do: false

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

  defp written(binding, settings, current?) do
    with {:ok, session} <- logged_in(),
         :ok <- connected(session, binding.resource, current?) do
      each([:read, :write], fn level ->
        name = Binding.session_role_name(binding, level)
        role = Binding.session_role(binding, level, settings.data_session_max_ttl)

        session
        |> SessionStore.current().put_role(name, role)
        |> openbao_result("Writing the OpenBao role #{name}")
      end)
    end
  end

  # What it is written from changed: written again, whether OpenBao holds one or not.
  defp connected(session, instance, false), do: connection_written(session, instance)

  defp connected(session, instance, true) do
    case SessionStore.current().connected?(session, instance) do
      {:ok, true} -> :ok
      {:ok, false} -> connection_written(session, instance)
      error -> openbao_result(error, "Reading OpenBao's connection to #{instance}")
    end
  end

  defp connection_written(session, instance) do
    case SessionStore.current().kept_password(session, instance) do
      {:ok, password} ->
        session
        |> SessionStore.current().connect(
          instance,
          Binding.sessions_connection(instance, password)
        )
        |> connection_result(instance)

      {:error, :not_found} ->
        {:error, "PasswordNotKept",
         "OpenBao keeps no password for ehos_sessions on #{instance}: the installation's " <>
           "administrator copies it from the Secret #{Binding.sessions_secret_name(instance)} " <>
           "in #{Binding.data_namespace()}, as #{@guide} says (D-167)."}

      error ->
        openbao_result(error, "Reading the kept password of ehos_sessions on #{instance}")
    end
  end

  defp connection_result({:error, :not_connected}, instance),
    do:
      {:error, "NotConnected",
       "OpenBao refuses its connection to #{instance} as ehos_sessions: OpenBao's log says " <>
         "why. If the Secret #{Binding.sessions_secret_name(instance)} holds another password " <>
         "than OpenBao keeps, the installation's administrator copies it again, as " <>
         "#{@guide} says (D-167)."}

  defp connection_result(result, instance),
    do: openbao_result(result, "Writing OpenBao's connection to #{instance}")

  defp logged_in do
    case SecretStore.current().session() do
      {:ok, session} -> {:ok, session}
      error -> openbao_result(error, "Logging in to OpenBao")
    end
  end

  defp revoked(session, name, written?) do
    deleted = SessionStore.current().delete_role(session, name)
    revoked = SessionStore.current().revoke(session, name)
    revoked_result(deleted, revoked, name, written?)
  end

  defp revoked_result(:ok, :ok, _name, _written?), do: :ok

  # Refused both: nothing the operator wrote is there, unless a pass recorded writing the roles,
  # and a policy narrowed since keeps the operator from ending what they issued.
  defp revoked_result({:error, :refused}, {:error, :refused}, _name, false), do: :ok

  # Its credentials are revoked; the role stays, which a narrowed policy keeps the operator from
  # removing, and which the installation's administrator removes.
  defp revoked_result({:error, :refused}, :ok, name, _written?) do
    Logger.warning(
      "OpenBao refuses the operator to remove the role #{name}: its credentials are revoked, " <>
        "and the role stays until the installation's administrator removes it (D-167)."
    )

    :ok
  end

  defp revoked_result(_deleted, {:error, :refused}, name, _written?),
    do:
      {:error, "SessionsNotEnded",
       "OpenBao refuses the operator to revoke the credentials on #{name}. The installation's " <>
         "administrator gives OpenBao its policies, as #{@guide} says (D-167)."}

  defp revoked_result(_deleted, _revoked, name, _written?),
    do:
      {:error, "SessionsNotEnded",
       "OpenBao did not take the removal of #{name} or its credentials: the removal waits for it."}

  # What OpenBao answered is in the operator's log (`SessionStoreImpl`), never in a message.
  defp openbao_result(:ok, _step), do: :ok

  defp openbao_result({:error, :refused}, step),
    do:
      {:error, "SessionsRefused",
       "#{step} failed: OpenBao refuses the operator. The installation's administrator gives " <>
         "OpenBao its policies, as #{@guide} says (D-167)."}

  defp openbao_result({:error, :unavailable}, step),
    do: {:error, "SessionsUnavailable", "#{step} failed: OpenBao did not answer as expected."}
end
