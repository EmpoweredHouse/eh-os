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
  """

  alias Ehos.Operator.Kube
  alias Ehos.Operator.Nats
  alias Ehos.Operator.Nats.{Connector, Jwt, Keys, Nkey, Settings}

  @storage "eventsAccountBytes"
  # The only writer of the storage: the pass's own status leaves it out (see storage_field/0).
  @field_manager "ehos-operator-accounts"
  @timeout 5_000
  @mib 1_048_576
  # How often a pass asks for the lock, about a second apart, before it leaves the account to the
  # next pass.
  @lock_retries 10
  # Rounds of the server's pages of 1024 stream names: far more than an account may have.
  @stream_rounds 16

  @doc """
  The field of an environment's status that records the storage of its account. Its only writer is
  this module's field manager: a pass that writes the rest of the status must leave it out, or it
  would take the field over with the value it read when it began.
  """
  @spec storage_field() :: String.t()
  def storage_field, do: @storage

  @doc """
  Makes the account of `environment`, an `EhosEnvironment` as the API server returned it, or makes
  it current: `:ok`; `{:no_room, message}` when it does not fit the server's store beside the
  others, and is not made; `{:error, message}` when NATS or the API server does not answer, to try
  again. `now` is when its JWT is issued, when it is pushed.
  """
  @spec ensure(K8s.Conn.t(), map(), Settings.t(), DateTime.t()) ::
          :ok | {:no_room, String.t()} | {:error, String.t()}
  def ensure(conn, environment, %Settings{} = settings, now) do
    %{"metadata" => %{"name" => name, "uid" => uid, "namespace" => namespace}} = environment
    limits = Settings.limits(settings, get_in(environment, ["spec", "type"]))

    with {:ok, keys} <- Keys.read(conn, namespace),
         {:ok, then} <- recorded(conn, environment, limits.storage, settings),
         :ok <- current(keys, Keys.account(keys, uid), name, limits, now) do
      then.()
    end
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

  # Pushed when the server's resolver lacks it, as after a lost volume, or holds other limits.
  defp current(keys, account, name, limits, now) do
    public = Nkey.public_key(account)

    with {:ok, held} <- held(public) do
      pushed_unless(
        limits_of(held) == Jwt.account_limits(limits),
        fn -> Jwt.account(keys.signing, public, name: name, issued_at: now, jetstream: limits) end
      )
    end
  end

  defp pushed_unless(true, _jwt), do: :ok
  defp pushed_unless(false, jwt), do: pushed(jwt.())

  defp limits_of(nil), do: nil

  defp limits_of(jwt) do
    with [_header, payload, _signature] <- String.split(jwt, "."),
         {:ok, json} <- Base.url_decode64(payload, padding: false),
         {:ok, %{"nats" => %{"limits" => limits}}} <- Jason.decode(json) do
      limits
    else
      _ -> nil
    end
  end

  defp pushed(jwt) do
    case request("$SYS.REQ.CLAIMS.UPDATE", jwt) do
      {:ok, %{"error" => %{} = error}} ->
        {:error, "NATS refused the account: #{described(error)}"}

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
      {:error, reason} -> {:error, unanswered(reason)}
    end
  end

  defp deleted(keys, public, now) do
    case request("$SYS.REQ.CLAIMS.DELETE", Jwt.deletion(keys.signing, [public], now)) do
      {:ok, %{"error" => %{} = error}} ->
        {:error, "NATS did not remove the account: #{described(error)}"}

      {:ok, _deleted} ->
        :ok

      {:error, message} ->
        {:error, message}
    end
  end

  # As a user of the account, issued for this alone and valid for minutes: deleting a stream
  # deletes its consumers. An account without JetStream has no streams, and nothing answers its
  # API, which the connection is told to say at once.
  defp streams_deleted(settings, ca, account, now) do
    seed = Nkey.new(:user)

    jwt =
      Jwt.user(account, Nkey.public_key(seed),
        name: "ehos-teardown",
        issued_at: now,
        expires_at: DateTime.add(now, 5, :minute)
      )

    user_settings =
      settings
      |> Nats.connection_settings(ca, %{seed: seed, jwt: jwt})
      |> Map.put(:no_responders, true)

    connector = Connector.current()

    case connector.connect(user_settings) do
      {:ok, connection} ->
        result = delete_streams(connector, connection)
        connector.close(connection)
        result

      {:error, _reason} ->
        {:error, "cannot connect to NATS as the account"}
    end
  end

  # The server answers at most a page of names, so the first page is listed again after each round
  # of deletions until it is empty. Each round deletes at least one stream, or fails.
  defp delete_streams(connector, connection, rounds \\ @stream_rounds)

  defp delete_streams(_connector, _connection, 0),
    do: {:error, "the account's streams were not all deleted; it is tried again"}

  defp delete_streams(connector, connection, rounds) do
    with {:ok, names} <- stream_names(connector, connection) do
      deleted_round(names, connector, connection, rounds)
    end
  end

  defp deleted_round([], _connector, _connection, _rounds), do: :ok

  defp deleted_round(names, connector, connection, rounds) do
    names
    |> Enum.reduce_while(:ok, fn name, :ok ->
      go_on(delete_stream(connector, connection, name))
    end)
    |> then(fn
      :ok -> delete_streams(connector, connection, rounds - 1)
      error -> error
    end)
  end

  defp go_on(:ok), do: {:cont, :ok}
  defp go_on(error), do: {:halt, error}

  defp stream_names(connector, connection) do
    case connector.request(connection, "$JS.API.STREAM.NAMES", "{}", @timeout) do
      {:error, :no_responders} -> {:ok, []}
      answer -> names(decoded(answer))
    end
  end

  defp names({:ok, %{"error" => %{} = error}}),
    do: {:error, "NATS did not list the streams: #{described(error)}"}

  defp names({:ok, reply}), do: {:ok, Map.get(reply, "streams") || []}
  defp names({:error, message}), do: {:error, message}

  defp delete_stream(connector, connection, name) do
    case decoded(connector.request(connection, "$JS.API.STREAM.DELETE.#{name}", "", @timeout)) do
      {:ok, %{"success" => true}} -> :ok
      {:ok, reply} -> {:error, "NATS did not delete the stream #{name}: #{described(reply)}"}
      {:error, message} -> {:error, message}
    end
  end

  defp request(subject, body),
    do: decoded(Connector.current().request(Nats.connection(), subject, body, @timeout))

  defp decoded({:ok, body}) do
    case Jason.decode(body) do
      {:ok, %{} = reply} -> {:ok, reply}
      _ -> {:error, "NATS answered something that is not a JSON object"}
    end
  end

  defp decoded({:error, reason}), do: {:error, unanswered(reason)}

  defp unanswered(:timeout), do: "NATS did not answer within #{div(@timeout, 1000)} seconds"
  defp unanswered(:not_connected), do: "the operator is not connected to NATS"
  defp unanswered(:no_responders), do: "nothing in NATS answers the request"
  defp unanswered(:refused), do: "NATS refused the request"

  defp described(%{"error" => %{} = error}), do: described(error)
  defp described(%{"description" => description}) when is_binary(description), do: description
  defp described(_reply), do: "no reason given"

  defp api_version, do: "#{Ehos.Cluster.group()}/v1alpha1"
end
