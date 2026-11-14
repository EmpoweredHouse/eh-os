defmodule Ehos.Keeper.Postgres do
  @moduledoc """
  The keeper's connection to one pod of an instance, as `ehos_keeper` with its client certificate
  (D-171), and the sweep it runs there.

  A sweep ends, with `pg_terminate_backend`, each client backend whose role is gone, and each
  backend of a session's role (`ehos_s_` and 20 characters) that has no sign-in or whose
  `VALID UNTIL` has passed. On the primary it then runs `DROP OWNED BY` for each session's role
  that `ehos_keeper` is a member of, once that role has no sign-in and no group, so CloudNativePG
  can drop it.

  The implementation is chosen at compile time with `config :ehos, Ehos.Keeper.Postgres, impl: …`.
  """

  @typedoc "Where and how a connection signs in."
  @type target :: %{
          address: :inet.ip4_address(),
          server_name: String.t(),
          certificate_dir: Path.t(),
          connect_timeout: pos_integer()
        }

  @typedoc """
  What one sweep did on one pod: the backends it ended, each with its role's name (`nil` for a
  role that is gone), and the sessions' roles whose owned objects it dropped.
  """
  @type swept :: %{
          ended: [%{pid: integer(), role: String.t() | nil}],
          dropped: [String.t()]
        }

  @doc """
  Starts a connection to `target`, linked to the caller. It signs in as `ehos_keeper` to `apps`
  over TLS, checks the server's certificate against `target.server_name` and the instance's CA,
  and gives up a sign-in after `target.connect_timeout`, then tries again in the background.
  """
  @callback connect(target()) :: {:ok, pid()} | {:error, String.t()}

  @doc "Runs one sweep over `conn`, each statement bounded by `timeout` milliseconds."
  @callback sweep(conn :: pid(), timeout :: pos_integer()) ::
              {:ok, swept()} | {:error, String.t()}

  @doc "Closes `conn`, without waiting for it to stop."
  @callback close(conn :: pid()) :: :ok

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Keeper.PostgresImpl do
  @moduledoc """
  Connects with Postgrex, one connection per pod, and sweeps with the statements below.
  """

  @behaviour Ehos.Keeper.Postgres

  # A session's role, whole (D-171): the admission policy holds every session's role to it.
  @session "^ehos_s_[a-z0-9]{20}$"

  # Client backends only: a walsender's or a background worker's are never a session's. A role
  # that is gone has no row in pg_roles; a superuser's backend is never selected, since no
  # session's role is one and a role that is gone is no longer one.
  #
  # pg_roles is read as of the statement's start, and pg_stat_activity after it: a role made since
  # has no row yet, and a backend that signed in as it would look like one whose role is gone. A
  # sign-in takes at most the instance's authentication_timeout, 5 seconds, from the backend's
  # start; one older than twice that signed in before the statement began.
  @ended """
  SELECT a.pid, r.rolname, pg_terminate_backend(a.pid)
  FROM pg_stat_activity a
  LEFT JOIN pg_roles r ON r.oid = a.usesysid
  WHERE a.backend_type = 'client backend'
    AND a.usesysid IS NOT NULL
    AND a.pid <> pg_backend_pid()
    AND ((r.oid IS NULL AND a.backend_start < statement_timestamp() - interval '10 seconds')
         OR (r.rolname ~ '#{@session}'
             AND (NOT r.rolcanlogin OR r.rolvaliduntil <= now())))
  """

  # The sessions' roles the operator made ehos_keeper a member of, on the primary alone, each
  # only once ended: no sign-in and no group, so a role lent before its end is never used.
  @lent """
  SELECT r.rolname
  FROM pg_auth_members m
  JOIN pg_roles r ON r.oid = m.roleid
  WHERE m.member = (SELECT oid FROM pg_roles WHERE rolname = current_user)
    AND r.rolname ~ '#{@session}'
    AND NOT r.rolcanlogin
    AND NOT EXISTS (SELECT 1 FROM pg_auth_members g WHERE g.member = r.oid)
    AND NOT pg_is_in_recovery()
  ORDER BY r.rolname
  """

  @impl true
  def connect(target) do
    dir = target.certificate_dir

    Postgrex.start_link(
      hostname: target.address |> :inet.ntoa() |> List.to_string(),
      port: 5432,
      database: "apps",
      username: "ehos_keeper",
      pool_size: 1,
      connect_timeout: target.connect_timeout,
      handshake_timeout: target.connect_timeout,
      # A sign-in refused, such as before pg_hba admits a new keeper's pod, is tried again within
      # the keeper's interval, so a session's end waits no longer for it.
      backoff_type: :exp,
      backoff_min: 1_000,
      backoff_max: 5_000,
      # Closed by ending the process: a cancel request to a pod that is gone would hold
      # DBConnection's watcher, which every new connection waits for.
      shutdown: :brutal_kill,
      parameters: [application_name: "ehos-keeper"],
      ssl: [
        verify: :verify_peer,
        cacertfile: Path.join(dir, "ca.crt"),
        certfile: Path.join(dir, "tls.crt"),
        keyfile: Path.join(dir, "tls.key"),
        # D-178: by address, the certificate checked against the instance's name.
        server_name_indication: String.to_charlist(target.server_name),
        customize_hostname_check: [
          match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
        ]
      ]
    )
    |> case do
      {:ok, conn} -> {:ok, conn}
      {:error, reason} -> {:error, described(reason)}
    end
  end

  @impl true
  def sweep(conn, timeout) do
    with {:ok, ended} <- rows(conn, @ended, timeout),
         {:ok, lent} <- rows(conn, @lent, timeout),
         {:ok, dropped} <- dropped(conn, lent, timeout) do
      {:ok,
       %{
         ended: for([pid, role, _signalled] <- ended, do: %{pid: pid, role: role}),
         dropped: dropped
       }}
    end
  end

  defp dropped(conn, lent, timeout) do
    Enum.reduce_while(lent, {:ok, []}, fn [role], {:ok, dropped} ->
      # The name matched the session's pattern above, so it needs no quoting beyond this.
      case rows(conn, ~s|DROP OWNED BY "#{role}"|, timeout) do
        {:ok, _rows} -> {:cont, {:ok, dropped ++ [role]}}
        {:error, message} -> {:halt, {:error, "DROP OWNED BY #{role}: #{message}"}}
      end
    end)
  end

  defp rows(conn, statement, timeout) do
    case Postgrex.query(conn, statement, [], timeout: timeout) do
      {:ok, %Postgrex.Result{rows: rows}} -> {:ok, rows || []}
      {:error, reason} -> {:error, described(reason)}
    end
  end

  # A start may fail with a reason that is no exception.
  defp described(reason) when is_exception(reason), do: Exception.message(reason)
  defp described(reason), do: Exception.format_exit(reason)

  # Asked, not waited for: stopping the pool cancels its query at the pod's address, which may
  # not answer when the pod is gone.
  @impl true
  def close(conn) do
    Process.exit(conn, :shutdown)
    :ok
  end
end
