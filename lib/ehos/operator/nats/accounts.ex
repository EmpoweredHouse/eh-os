defmodule Ehos.Operator.Nats.Accounts do
  @moduledoc """
  An environment's NATS account (D-206): made when the environment is, with JetStream limits for
  its type, and removed with its streams, which take their consumers, when the environment is.

  The account's key is derived from the operator's signing key and the environment's uid
  (`Ehos.Operator.Nats.Keys.account/2`). The operator pushes the account's JWT through the system
  account (`$SYS.REQ.CLAIMS.UPDATE`), over the connection `Ehos.Operator.Nats` keeps, only when the
  server's resolver does not hold it with these limits: a periodic pass that finds it current
  writes nothing. It removes the account with `$SYS.REQ.CLAIMS.DELETE`, after it deletes the
  account's streams as a user of the account, since NATS keeps an account's streams when the
  account goes.

  Every account's storage together fits the server's store (D-206's second sum), which NATS also
  holds: it gives no JetStream to an account past it. Each `EhosEnvironment` whose account was made
  carries its storage in its status, `eventsAccountBytes`, written only by the field manager
  `ehos-operator-accounts`, before the account is first pushed, under a lock on the node, so two
  environments reconciled at once never both take the last room. An account that does not fit is
  not made: an ephemeral environment then waits, and a production one is ready without it.

  A bus proxy's user that is replaced while still valid, or whose proxy goes, is revoked in the account
  (`revoke/4`): the environment's status keeps each revoked user with when it was revoked,
  `eventsRevokedUsers`, written only by the field manager `ehos-operator-revocations`, for as long
  as a user lasts, and the account's JWT carries them. So a lost volume, which takes the JWT the
  server held, loses no revocation: the account is pushed again with them.
  """

  alias Ehos.Operator.Kube
  alias Ehos.Operator.Nats
  alias Ehos.Operator.Nats.{Connector, JetStream, Jwt, Keys, Nkey, Settings, Users}

  @storage "eventsAccountBytes"
  @revoked "eventsRevokedUsers"
  # The only writer of the revoked users, apart from the storage's, so neither drops the other.
  @revocations_manager "ehos-operator-revocations"
  # As many as the definition keeps: a pass that would revoke one more waits.
  @max_revoked 1000
  # The only writer of the storage: the pass's own status leaves it out (see storage_field/0).
  @field_manager "ehos-operator-accounts"
  @timeout 5_000
  @mib 1_048_576
  # How often a pass asks for the lock, about a second apart, before it leaves the account to the
  # next pass.
  @lock_retries 10

  @doc """
  The field of an environment's status that records the storage of its account. Its only writer is
  this module's field manager: a pass that writes the rest of the status must leave it out, or it
  would take the field over with the value it read when it began.
  """
  @spec storage_field() :: String.t()
  def storage_field, do: @storage

  @doc """
  The field of an environment's status that records the users its account revokes. Its only writer
  is `revoke/4`: a pass that writes the rest of the status must leave it out, as `storage_field/0`.
  """
  @spec revoked_field() :: String.t()
  def revoked_field, do: @revoked

  @doc """
  Makes the account of `environment`, an `EhosEnvironment` as the API server returned it, or makes
  it current: `:ok`; `{:no_room, message}` when it does not fit the server's store beside the
  others, and is not made; `{:error, message}` when NATS or the API server does not answer, to try
  again. `now` is when its JWT is issued, when it is pushed.
  """
  @spec ensure(K8s.Conn.t(), map(), Settings.t(), DateTime.t()) ::
          :ok | {:no_room, String.t()} | {:error, String.t()}
  def ensure(conn, environment, %Settings{} = settings, now) do
    %{"metadata" => %{"uid" => uid, "namespace" => namespace}} = environment
    limits = Settings.limits(settings, get_in(environment, ["spec", "type"]))

    with {:ok, keys} <- Keys.read(conn, namespace),
         {:ok, then} <- recorded(conn, environment, limits.storage, settings),
         :ok <-
           locked(fn ->
             current(conn, environment, {keys, Keys.account(keys, uid)}, limits, now)
           end) do
      then.()
    end
  end

  @doc """
  Revokes `user`, a user's public key and when it was issued in Unix seconds, in the account of
  `environment`, an `EhosEnvironment` as the API server returned it, at `now`, or at its issue if
  the clock reads earlier, since NATS refuses only a JWT issued at or before the time revoked:
  recorded in the environment's status, then pushed in the account's
  JWT when the server holds the account, with the limits it holds; one it does not hold yet gets
  the revocation when `ensure/4` pushes it. `:ok`, also when the environment is gone, whose account
  goes with it; `{:full, message}` when the account revokes as many users as it keeps, the user not
  revoked; `{:error, message}` to try again, the user not yet revoked.
  """
  @spec revoke(K8s.Conn.t(), map(), {String.t(), integer()}, DateTime.t()) ::
          :ok | {:full, String.t()} | {:error, String.t()}
  def revoke(conn, environment, {_public_key, _issued_at} = user, now) do
    locked(fn ->
      case fresh(conn, environment) do
        {:ok, nil} -> :ok
        {:ok, fresh} -> revoked(conn, fresh, user, now)
        {:error, message} -> {:error, message}
      end
    end)
  end

  @doc """
  The public keys the account of `environment`, an `EhosEnvironment` as the API server returned it,
  revokes at `now`, as its status records them.
  """
  @spec revoked(map(), DateTime.t()) :: [String.t()]
  def revoked(environment, now), do: Map.keys(revocations(environment, now))

  defp revoked(conn, environment, {public_key, issued_at}, now) do
    %{"metadata" => %{"name" => name, "uid" => uid, "namespace" => namespace}} = environment

    entries =
      environment
      |> revocations(now)
      |> Map.put(public_key, max(DateTime.to_unix(now), issued_at))

    with :ok <- bounded(entries),
         :ok <- marked_revoked(conn, environment, entries),
         {:ok, keys} <- Keys.read(conn, namespace),
         public = Nkey.public_key(Keys.account(keys, uid)),
         {:ok, held} <- held(public) do
      repushed(held, {keys, public, name}, entries, now)
    end
  end

  defp bounded(entries) when map_size(entries) <= @max_revoked, do: :ok

  defp bounded(_entries),
    do:
      {:full,
       "the environment's account revokes #{@max_revoked} users already, the most it keeps; " <>
         "the oldest expire within 30 days"}

  # The revoked users still within a user's lifetime, each at the latest time it was revoked.
  defp revocations(environment, now) do
    oldest = DateTime.to_unix(now) - Users.lifetime()

    for %{"user" => user, "at" => at} <- get_in(environment, ["status", @revoked]) || [],
        is_binary(user) and is_integer(at) and at > oldest,
        reduce: %{} do
      kept -> Map.update(kept, user, at, &max(&1, at))
    end
  end

  # The uid makes the API server refuse it for another object made since under the same name.
  defp marked_revoked(conn, environment, entries) do
    %{"apiVersion" => api_version, "kind" => kind, "metadata" => metadata} = environment

    list =
      entries
      |> Enum.sort_by(fn {user, at} -> {at, user} end)
      |> Enum.map(fn {user, at} -> %{"user" => user, "at" => at} end)

    object = %{
      "apiVersion" => api_version,
      "kind" => kind,
      "metadata" => Map.take(metadata, ["name", "namespace", "uid"]),
      "status" => %{@revoked => list}
    }

    case Kube.current().apply_status_as(conn, object, @revocations_manager) do
      :ok ->
        :ok

      {:error, reason} ->
        {:error, "cannot record the revocation: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  # The environment as the API server holds it now: a pass's own copy may predate a revocation.
  defp fresh(conn, %{"metadata" => %{"name" => name, "namespace" => namespace, "uid" => uid}}) do
    case Kube.current().get(conn, api_version(), "EhosEnvironment", namespace, name) do
      {:ok, %{"metadata" => %{"uid" => ^uid}} = environment} ->
        {:ok, environment}

      {:ok, _another} ->
        {:ok, nil}

      {:error, :not_found} ->
        {:ok, nil}

      {:error, reason} ->
        {:error, "cannot read the environment: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp repushed(nil, _account, _entries, _now), do: :ok

  defp repushed(jwt, account, entries, now),
    do: repushed_with(jwt, limits_of(jwt), account, {entries, now})

  # A JWT whose limits cannot be read is pushed again by `ensure/4`, with the environment's: until
  # then the revocation is recorded and not in force, so the caller tries again.
  defp repushed_with(_jwt, nil, _account, _entries_now),
    do:
      {:error,
       "the account's JWT on the server has no limits the operator can read; the environment's " <>
         "next pass pushes it again, with the revocation"}

  defp repushed_with(jwt, limits, {keys, public, name}, {entries, now}) do
    pushed(
      Jwt.account(keys.signing, public,
        name: name,
        issued_at: issued_after(jwt, now),
        limits: limits,
        revocations: entries
      )
    )
  end

  @doc """
  Removes the account of the environment whose uid is `environment_uid`, with its streams: `:ok`,
  also when it was never made or is gone already; `{:error, message}` to try again. `namespace` is
  where the keys and the CA's copy are.
  """
  @spec remove(K8s.Conn.t(), String.t(), String.t(), Settings.t(), DateTime.t()) ::
          :ok | {:error, String.t()}
  def remove(conn, namespace, environment_uid, %Settings{} = settings, now) do
    with {:ok, keys} <- Keys.read(conn, namespace),
         account = Keys.account(keys, environment_uid),
         {:ok, held} <- held(Nkey.public_key(account)) do
      removed(held, conn, namespace, {keys, account}, settings, now)
    end
  end

  defp removed(nil, _conn, _namespace, _keys, _settings, _now), do: :ok

  defp removed(_jwt, conn, namespace, {keys, account}, settings, now) do
    with {:ok, ca} <- Nats.ca(conn, namespace),
         :ok <- streams_deleted(settings, ca, account, now),
         do: deleted(keys, Nkey.public_key(account), now)
  end

  # What is recorded before the push, and what after it. Recorded already at this storage: counted,
  # and not asked again whether it fits. Smaller than recorded: the larger stays counted until NATS
  # holds the smaller account, then the smaller is recorded. Larger, or none: recorded first, if it
  # fits.
  defp recorded(conn, environment, storage, settings),
    do: recorded(stored(environment), conn, environment, storage, settings)

  defp recorded(storage, _conn, _environment, storage, _settings), do: {:ok, fn -> :ok end}

  defp recorded(stored, conn, environment, storage, _settings) when stored > storage,
    do: {:ok, fn -> locked(fn -> marked(conn, environment, storage) end) end}

  defp recorded(_stored, conn, environment, storage, settings) do
    with :ok <- locked(fn -> fitted(conn, environment, storage, settings) end),
         do: {:ok, fn -> :ok end}
  end

  # One pass at a time on this node, which alone runs the controllers (the lease).
  defp locked(fun) do
    case :global.trans({__MODULE__, self()}, fun, [node()], @lock_retries) do
      :aborted -> {:error, "another pass holds the record of the accounts; it is tried again"}
      result -> result
    end
  end

  defp fitted(conn, environment, storage, settings) do
    with :ok <- room(conn, environment, storage, settings),
         do: marked(conn, environment, storage)
  end

  # D-206's second sum: the accounts of the other environments that have one, and this one's.
  defp room(conn, %{"metadata" => %{"uid" => uid, "namespace" => namespace}}, storage, settings) do
    case Kube.current().list_namespace(conn, api_version(), "EhosEnvironment", namespace) do
      {:ok, environments} ->
        taken =
          for %{"metadata" => %{"uid" => other}} = environment <- environments,
              other != uid,
              do: stored(environment)

        fits(Enum.sum(taken), storage, settings.store_bytes)

      {:error, reason} ->
        {:error, "cannot list the environments: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp fits(taken, storage, store) when taken + storage <= store, do: :ok

  defp fits(taken, storage, store),
    do:
      {:no_room,
       "The server for events has no room for this environment's account: it needs " <>
         "#{mib(storage)} MiB, and the accounts of the other environments hold #{mib(taken)} " <>
         "of #{mib(store)} MiB. It is made once another environment is removed."}

  defp stored(environment) do
    case get_in(environment, ["status", @storage]) do
      bytes when is_integer(bytes) and bytes > 0 -> bytes
      _none -> 0
    end
  end

  defp mib(bytes), do: div(bytes, @mib)

  # Recorded before the account is pushed, so the next one counts it whatever the push does. The
  # uid makes the API server refuse it for another object made since under the same name.
  defp marked(conn, environment, storage) do
    %{"apiVersion" => api_version, "kind" => kind, "metadata" => metadata} = environment

    object = %{
      "apiVersion" => api_version,
      "kind" => kind,
      "metadata" => Map.take(metadata, ["name", "namespace", "uid"]),
      "status" => %{@storage => storage}
    }

    case Kube.current().apply_status_as(conn, object, @field_manager) do
      :ok -> :ok
      {:error, reason} -> {:error, "cannot record the account: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  # Pushed when the server's resolver lacks it, as after a lost volume, or holds other limits or
  # revocations than the environment's, read again under the lock.
  defp current(conn, environment, {keys, account}, limits, now) do
    public = Nkey.public_key(account)
    name = environment["metadata"]["name"]

    with {:ok, fresh} <- fresh(conn, environment),
         revocations = revocations(fresh || environment, now),
         {:ok, held} <- held(public) do
      wanted = Jwt.account_limits(limits)

      pushed_unless(
        claims_of(held)["limits"] == wanted and revocations_of(held) == revocations,
        fn ->
          Jwt.account(keys.signing, public,
            name: name,
            issued_at: issued_after(held, now),
            limits: wanted,
            revocations: revocations
          )
        end
      )
    end
  end

  defp pushed_unless(true, _jwt), do: :ok
  defp pushed_unless(false, jwt), do: pushed(jwt.())

  # NATS keeps the newer of two JWTs of an account: a push in the same second as the last one is
  # issued a second after it.
  defp issued_after(nil, now), do: now

  defp issued_after(held, now) do
    case claims_of(held)["iat"] do
      iat when is_integer(iat) -> DateTime.from_unix!(max(DateTime.to_unix(now), iat + 1))
      _none -> now
    end
  end

  defp limits_of(jwt), do: claims_of(jwt)["limits"]

  defp revocations_of(jwt) do
    case claims_of(jwt)["revocations"] do
      %{} = revocations -> revocations
      _none -> %{}
    end
  end

  defp claims_of(nil), do: %{}

  defp claims_of(jwt) do
    with [_header, payload, _signature] <- String.split(jwt, "."),
         {:ok, json} <- Base.url_decode64(payload, padding: false),
         {:ok, %{"iat" => iat, "nats" => %{} = nats}} <- Jason.decode(json) do
      Map.put(nats, "iat", iat)
    else
      _ -> %{}
    end
  end

  defp pushed(jwt) do
    case request("$SYS.REQ.CLAIMS.UPDATE", jwt) do
      {:ok, %{"error" => %{} = error}} ->
        {:error, "NATS refused the account: #{JetStream.described(error)}"}

      {:ok, _updated} ->
        :ok

      {:error, message} ->
        {:error, message}
    end
  end

  # The account's JWT as the server's resolver holds it, or `nil` when it holds none.
  defp held(public) do
    case Connector.current().request(
           Nats.connection(),
           "$SYS.REQ.ACCOUNT.#{public}.CLAIMS.LOOKUP",
           "",
           @timeout
         ) do
      {:ok, ""} -> {:ok, nil}
      {:ok, jwt} -> {:ok, jwt}
      {:error, reason} -> {:error, JetStream.unanswered(reason)}
    end
  end

  defp deleted(keys, public, now) do
    case request("$SYS.REQ.CLAIMS.DELETE", Jwt.deletion(keys.signing, [public], now)) do
      {:ok, %{"error" => %{} = error}} ->
        {:error, "NATS did not remove the account: #{JetStream.described(error)}"}

      {:ok, _deleted} ->
        :ok

      {:error, message} ->
        {:error, message}
    end
  end

  # As a user of the account, issued for this alone: deleting a stream deletes its consumers.
  defp streams_deleted(settings, ca, account, now) do
    JetStream.as_account(settings, ca, account, now, "ehos-teardown", &delete_streams/1)
  end

  defp delete_streams(connection) do
    case JetStream.stream_names(connection) do
      {:ok, names} ->
        Enum.reduce_while(names, :ok, &go_on(JetStream.delete_stream(connection, &1), &2))

      # An account the server gave no JetStream has no streams.
      {:error, :no_jetstream} ->
        :ok

      {:error, message} ->
        {:error, message}
    end
  end

  defp go_on(:ok, :ok), do: {:cont, :ok}
  defp go_on(error, :ok), do: {:halt, error}

  defp request(subject, body), do: JetStream.request(Nats.connection(), subject, body)

  defp api_version, do: "#{Ehos.Cluster.group()}/v1alpha1"
end
