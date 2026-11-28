defmodule Ehos.Operator.Nats.Accounts do
  @moduledoc """
  An environment's NATS account (D-206): made when the environment is, with JetStream limits for
  its type, and removed with its streams, which take their consumers, when the environment is.

  The account's key is derived from the operator's signing key and the environment's uid
  (`Ehos.Operator.Nats.Keys.account/2`). The operator pushes the account's JWT through the system
  account (`$SYS.REQ.CLAIMS.UPDATE`), over the connection `Ehos.Operator.Nats` keeps, and removes
  it with `$SYS.REQ.CLAIMS.DELETE`, after it deletes the account's streams as a user of the account.

  Every account's storage together fits the server's store (D-206's second sum). Each
  `EhosEnvironment` whose account was made carries its storage in its status, `eventsAccountBytes`,
  written before the account is pushed, and the operator adds them up under one lock, so two
  environments reconciled at once never both take the last room. The pass that made it writes the
  same value with the rest of the status. An ephemeral environment whose account would
  not fit is refused; a production one always gets its account.
  """

  alias Ehos.Operator.Kube
  alias Ehos.Operator.Nats
  alias Ehos.Operator.Nats.{Connector, Jwt, Keys, Nkey, Settings}

  @storage "eventsAccountBytes"
  # The field manager of the storage written under the lock, apart from the pass's own status.
  @field_manager "ehos-operator-accounts"
  @timeout 5_000
  @mib 1_048_576

  @doc "The field of an environment's status that records the storage of its account."
  @spec storage_field() :: String.t()
  def storage_field, do: @storage

  @doc "The storage of the account of an environment of `type`, as its status records it."
  @spec storage(Settings.t(), String.t()) :: pos_integer()
  def storage(%Settings{} = settings, type), do: Settings.limits(settings, type).storage

  @doc """
  Makes the account of `environment`, an `EhosEnvironment` as the API server returned it, or makes
  it current: `:ok`; `{:no_room, message}` for an ephemeral environment whose account does not fit
  the server's store, which is not made; `{:error, message}` when NATS or the API server does not
  answer, to try again. `now` is when its JWT is issued.
  """
  @spec ensure(K8s.Conn.t(), map(), Settings.t(), DateTime.t()) ::
          :ok | {:no_room, String.t()} | {:error, String.t()}
  def ensure(conn, environment, %Settings{} = settings, now) do
    %{"metadata" => %{"name" => name, "uid" => uid, "namespace" => namespace}} = environment
    limits = Settings.limits(settings, get_in(environment, ["spec", "type"]))

    :global.trans({__MODULE__, :accounts}, fn ->
      with :ok <- room(conn, environment, limits.storage, settings),
           {:ok, keys} <- Keys.read(conn, namespace),
           :ok <- marked(conn, environment, limits.storage) do
        account = Keys.account(keys, uid)

        keys.signing
        |> Jwt.account(Nkey.public_key(account),
          name: name,
          issued_at: now,
          jetstream: limits
        )
        |> pushed()
      end
    end)
  end

  @doc """
  Removes the account of the environment whose uid is `environment_uid`, with its streams: `:ok`,
  also when it was never made or is gone already; `{:error, message}` to try again. `namespace` is
  where the keys and the CA's copy are.
  """
  @spec remove(K8s.Conn.t(), String.t(), String.t(), Settings.t(), DateTime.t()) ::
          :ok | {:error, String.t()}
  def remove(conn, namespace, environment_uid, %Settings{} = settings, now) do
    with {:ok, keys} <- Keys.read(conn, namespace) do
      account = Keys.account(keys, environment_uid)
      public = Nkey.public_key(account)

      case pushed?(public) do
        {:ok, false} ->
          :ok

        {:ok, true} ->
          with {:ok, ca} <- Nats.ca(conn, namespace),
               :ok <- streams_deleted(settings, ca, account, now) do
            deleted(keys, public, now)
          end

        {:error, message} ->
          {:error, message}
      end
    end
  end

  # D-206's second sum: the accounts of the other environments that have one, and this one's.
  defp room(conn, %{"spec" => %{"type" => "ephemeral"}} = environment, storage, settings) do
    %{"metadata" => %{"uid" => uid, "namespace" => namespace}} = environment

    case Kube.current().list_namespace(conn, api_version(), "EhosEnvironment", namespace) do
      {:ok, environments} ->
        taken =
          for %{"metadata" => metadata} = other <- environments,
              metadata["uid"] != uid,
              reduce: 0 do
            sum -> sum + stored(other)
          end

        if taken + storage <= settings.store_bytes,
          do: :ok,
          else: {:no_room, no_room(storage, taken, settings.store_bytes)}

      {:error, reason} ->
        {:error, "cannot list the environments: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  defp room(_conn, _production, _storage, _settings), do: :ok

  defp stored(environment) do
    case get_in(environment, ["status", @storage]) do
      bytes when is_integer(bytes) and bytes > 0 -> bytes
      _none -> 0
    end
  end

  defp no_room(storage, taken, store),
    do:
      "The server for events has no room for this environment: its account needs " <>
        "#{mib(storage)} MiB, and the accounts of the other environments hold #{mib(taken)} " <>
        "of #{mib(store)} MiB. The environment waits until another one is removed."

  defp mib(bytes), do: div(bytes, @mib)

  # Recorded before the account is pushed, so the next one counts it whatever the push does.
  defp marked(conn, environment, storage) do
    if stored(environment) == storage do
      :ok
    else
      %{"apiVersion" => api_version, "kind" => kind, "metadata" => metadata} = environment

      object = %{
        "apiVersion" => api_version,
        "kind" => kind,
        "metadata" => Map.take(metadata, ["name", "namespace"]),
        "status" => %{@storage => storage}
      }

      case Kube.current().apply_status_as(conn, object, @field_manager) do
        :ok ->
          :ok

        {:error, reason} ->
          {:error, "cannot record the account: #{Ehos.Cluster.describe(reason)}"}
      end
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

  # Whether the server's resolver holds the account: it answers its JWT, or nothing.
  defp pushed?(public) do
    case Connector.current().request(
           Nats.connection(),
           "$SYS.REQ.ACCOUNT.#{public}.CLAIMS.LOOKUP",
           "",
           @timeout
         ) do
      {:ok, ""} -> {:ok, false}
      {:ok, _jwt} -> {:ok, true}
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

  # As a user of the account, issued for this alone: deleting a stream deletes its consumers.
  defp streams_deleted(settings, ca, account, now) do
    seed = Nkey.new(:user)
    jwt = Jwt.user(account, Nkey.public_key(seed), name: "ehos-teardown", issued_at: now)
    connector = Connector.current()

    case connector.connect(Nats.connection_settings(settings, ca, %{seed: seed, jwt: jwt})) do
      {:ok, connection} ->
        result = delete_streams(connector, connection)
        :ok = connector.close(connection)
        result

      {:error, reason} ->
        {:error, "cannot connect to NATS as the account: #{inspect(reason)}"}
    end
  end

  defp delete_streams(connector, connection) do
    with {:ok, names} <- stream_names(connector, connection) do
      Enum.reduce_while(names, :ok, fn name, :ok ->
        case decoded(connector.request(connection, "$JS.API.STREAM.DELETE.#{name}", "", @timeout)) do
          {:ok, %{"success" => true}} ->
            {:cont, :ok}

          {:ok, reply} ->
            {:halt, {:error, "NATS did not delete the stream #{name}: #{described(reply)}"}}

          {:error, message} ->
            {:halt, {:error, message}}
        end
      end)
    end
  end

  # An account has at most a few streams, under the server's page of 1024 names.
  defp stream_names(connector, connection) do
    case decoded(connector.request(connection, "$JS.API.STREAM.NAMES", "{}", @timeout)) do
      {:ok, %{"error" => %{} = error}} ->
        {:error, "NATS did not list the streams: #{described(error)}"}

      {:ok, reply} ->
        {:ok, Map.get(reply, "streams") || []}

      {:error, message} ->
        {:error, message}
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

  defp described(%{"error" => %{} = error}), do: described(error)
  defp described(%{"description" => description}) when is_binary(description), do: description
  defp described(_reply), do: "no reason given"

  defp api_version, do: "#{Ehos.Cluster.group()}/v1alpha1"
end
