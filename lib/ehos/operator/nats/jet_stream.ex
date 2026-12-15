defmodule Ehos.Operator.Nats.JetStream do
  @moduledoc """
  The JetStream API of one environment's account, as the operator calls it (D-206): a connection as
  a user of the account, issued for one pass and valid for minutes, and the requests that list,
  make, read and delete its streams and consumers.

  The requests are those of NATS's JetStream API, sent through `Ehos.Operator.Nats.Connector` with a
  timeout of their own: gnat's `Gnat.Jetstream.API` functions wait a minute for each answer, which
  would hold an operator's pass, and cannot be replaced in a test.
  """

  alias Ehos.Operator.Nats
  alias Ehos.Operator.Nats.{Connector, Jwt, Nkey, Settings}

  @timeout 5_000
  # How long the pass's user may connect: a pass takes seconds.
  @user_minutes 5

  @doc """
  Runs `fun` with a connection to the server in `settings`, checked against `ca`, as a user named
  `name` of `account`, an account's seed, issued at `now`, which may only call the JetStream API,
  publish on the subjects `publish` names, and take its own replies; closes the connection, also when `fun` raises, and answers what `fun`
  answered, or `{:error, message}` when the server refuses the connection.

  The connection is told to say at once when nothing answers a request: an account without
  JetStream has nothing answering its API.
  """
  @spec as_account(
          Settings.t(),
          binary(),
          String.t(),
          DateTime.t(),
          String.t(),
          (pid() -> result),
          [String.t()]
        ) :: result | {:error, String.t()}
        when result: term()
  def as_account(%Settings{} = settings, ca, account, now, name, fun, publish \\ []) do
    seed = Nkey.new(:user)
    # The user's replies come to an inbox of its own, so it reads no other user's.
    inbox = "_INBOX.#{Nkey.public_key(seed)}."

    jwt =
      Jwt.user(account, Nkey.public_key(seed),
        name: name,
        issued_at: now,
        expires_at: DateTime.add(now, @user_minutes, :minute),
        publish: ["$JS.API.>" | publish],
        subscribe: [inbox <> ">"]
      )

    user_settings =
      settings
      |> Nats.connection_settings(ca, %{seed: seed, jwt: jwt})
      |> Map.merge(%{no_responders: true, inbox_prefix: inbox})

    connector = Connector.current()

    case connector.connect(user_settings) do
      {:ok, connection} ->
        try do
          fun.(connection)
        after
          connector.close(connection)
        end

      {:error, _reason} ->
        {:error, "cannot connect to NATS as the account"}
    end
  end

  @doc """
  The names of the account's streams, every page of them, or `{:error, :no_jetstream}` when nothing
  answers the account's JetStream API, as for an account the server gave no JetStream.
  """
  @spec stream_names(pid()) :: {:ok, [String.t()]} | {:error, String.t() | :no_jetstream}
  def stream_names(connection),
    do: names(connection, "$JS.API.STREAM.NAMES", "streams", "the streams", [])

  @doc """
  The configuration of the stream `name`, as NATS holds it, or `nil` when it holds none.
  """
  @spec stream(pid(), String.t()) :: {:ok, map() | nil} | {:error, String.t()}
  def stream(connection, name) do
    case request(connection, "$JS.API.STREAM.INFO.#{name}", "") do
      {:ok, %{"error" => %{"code" => 404}}} ->
        {:ok, nil}

      {:ok, %{"error" => %{} = error}} ->
        {:error, "NATS did not say what #{name} is: #{described(error)}"}

      {:ok, %{"config" => config}} ->
        {:ok, config}

      {:ok, _reply} ->
        {:error, "NATS did not say what #{name} is: no configuration given"}

      {:error, message} ->
        {:error, message}
    end
  end

  @doc """
  What NATS holds of the stream `name`: its `config` and its `state`, the state counting in
  `state.subjects` how many messages of each subject `subjects` matches it holds, and no count of
  any subject without `subjects`; `nil` when it holds no such stream.
  """
  @spec stream_info(pid(), String.t(), String.t() | nil) ::
          {:ok, map() | nil} | {:error, String.t()}
  def stream_info(connection, name, subjects \\ nil) do
    body = if subjects, do: Jason.encode!(%{"subjects_filter" => subjects}), else: ""

    case request(connection, "$JS.API.STREAM.INFO.#{name}", body) do
      {:ok, %{"error" => %{"code" => 404}}} ->
        {:ok, nil}

      {:ok, %{"error" => %{} = error}} ->
        {:error, "NATS did not say what #{name} holds: #{described(error)}"}

      {:ok, %{"config" => %{}, "state" => %{}} = info} ->
        {:ok, Map.take(info, ["config", "state", "created"])}

      {:ok, _reply} ->
        {:error, "NATS did not say what #{name} holds: no state given"}

      {:error, message} ->
        {:error, message}
    end
  end

  @doc """
  What NATS holds of the consumer `name` of `stream`, as its `$JS.API.CONSUMER.INFO` answers it:
  how many messages it has not delivered (`num_pending`), how many it delivered and waits for an
  acknowledgement of (`num_ack_pending`), how many of those it delivered again
  (`num_redelivered`), and its `ack_floor`; `nil` when it holds no such consumer.
  """
  @spec consumer_info(pid(), String.t(), String.t()) :: {:ok, map() | nil} | {:error, String.t()}
  def consumer_info(connection, stream, name) do
    case request(connection, "$JS.API.CONSUMER.INFO.#{stream}.#{name}", "") do
      {:ok, %{"error" => %{"code" => 404}}} ->
        {:ok, nil}

      {:ok, %{"error" => %{} = error}} ->
        {:error,
         "NATS did not say what the consumer #{name} of #{stream} holds: #{described(error)}"}

      {:ok, %{"ack_floor" => %{}} = info} ->
        {:ok, info}

      {:ok, _reply} ->
        {:error, "NATS did not say what the consumer #{name} of #{stream} holds: no state given"}

      {:error, message} ->
        {:error, message}
    end
  end

  @doc """
  Makes the stream `config` names, or, with `:update`, changes the one NATS holds to it.
  """
  @spec put_stream(pid(), map(), :create | :update) :: :ok | {:error, String.t()}
  def put_stream(connection, %{"name" => name} = config, action) do
    verb = if action == :create, do: "CREATE", else: "UPDATE"

    connection
    |> request("$JS.API.STREAM.#{verb}.#{name}", Jason.encode!(config))
    |> done("NATS did not #{if action == :create, do: "make", else: "change"} the stream #{name}")
    |> ok()
  end

  @doc "Deletes the stream `name`, with its consumers and messages; `:ok` also when it is gone."
  @spec delete_stream(pid(), String.t()) :: :ok | {:error, String.t()}
  def delete_stream(connection, name) do
    connection
    |> request("$JS.API.STREAM.DELETE.#{name}", "")
    |> gone_or_done("NATS did not delete the stream #{name}")
  end

  @doc """
  The names of the consumers of the stream `stream`, every page of them, or
  `{:error, :no_jetstream}` as `stream_names/1` says.
  """
  @spec consumer_names(pid(), String.t()) ::
          {:ok, [String.t()]} | {:error, String.t() | :no_jetstream}
  def consumer_names(connection, stream),
    do:
      names(
        connection,
        "$JS.API.CONSUMER.NAMES.#{stream}",
        "consumers",
        "the consumers of #{stream}",
        []
      )

  @doc """
  What NATS holds of each consumer of `stream`, as it lists them with their configuration and
  when it made each (D-226), in pages; none for a stream that is gone. NATS answers each with its
  state too, which costs it what a read of the consumer does; a stream holds the consumers of the
  grants on its publisher's events in one environment, which are few.
  """
  @spec consumers(pid(), String.t()) :: {:ok, [map()]} | {:error, String.t() | :no_jetstream}
  def consumers(connection, stream),
    do:
      names(
        connection,
        "$JS.API.CONSUMER.LIST.#{stream}",
        "consumers",
        "the consumers of #{stream}",
        []
      )

  @doc """
  Makes the durable consumer `config` names on `stream`; refused when one of that name is there
  with another configuration. D-226: refused also when NATS answers the consumer it made without
  the metadata `config` gives it, as a server before 2.10 does, which keeps none.
  """
  @spec create_consumer(pid(), String.t(), map()) :: :ok | {:error, String.t()}
  def create_consumer(connection, stream, %{"durable_name" => name} = config) do
    body = Jason.encode!(%{"stream_name" => stream, "config" => config, "action" => "create"})

    connection
    |> request("$JS.API.CONSUMER.CREATE.#{stream}.#{name}", body)
    |> done("NATS did not make the consumer #{name} of #{stream}")
    |> with_metadata(config, "NATS made the consumer #{name} of #{stream}")
  end

  @doc """
  Changes the durable consumer `config` names on `stream` to `config`, as NATS lets it change one
  (D-216): its limits on deliveries, its filters and its metadata, never where it starts. Refused,
  as `create_consumer/3` is, when NATS answers it without the metadata `config` gives it.
  """
  @spec update_consumer(pid(), String.t(), map()) :: :ok | {:error, String.t()}
  def update_consumer(connection, stream, %{"durable_name" => name} = config) do
    body = Jason.encode!(%{"stream_name" => stream, "config" => config, "action" => "update"})

    connection
    |> request("$JS.API.CONSUMER.CREATE.#{stream}.#{name}", body)
    |> done("NATS did not change the consumer #{name} of #{stream}")
    |> with_metadata(config, "NATS changed the consumer #{name} of #{stream}")
  end

  @doc """
  Deletes from the stream `stream` every message on a subject `subject` matches: `:ok`, also when
  NATS holds no such stream.
  """
  @spec purge(pid(), String.t(), String.t()) :: :ok | {:error, String.t()}
  def purge(connection, stream, subject) do
    connection
    |> request("$JS.API.STREAM.PURGE.#{stream}", Jason.encode!(%{"filter" => subject}))
    |> gone_or_done("NATS did not delete the messages on #{subject} of #{stream}")
  end

  @doc """
  The message of `stream` that `query` names, `$JS.API.STREAM.MSG.GET`'s request: `%{"seq" => n}`,
  or with `"next_by_subj"` the first at or after it on a subject: its `subject`, `seq`, `time`,
  `data` and `headers`, decoded; `nil` when the stream holds none.
  """
  @spec message(pid(), String.t(), map()) :: {:ok, map() | nil} | {:error, String.t()}
  def message(connection, stream, query) do
    case request(connection, "$JS.API.STREAM.MSG.GET.#{stream}", Jason.encode!(query)) do
      {:ok, %{"error" => %{"code" => 404}}} ->
        {:ok, nil}

      {:ok, %{"error" => %{} = error}} ->
        {:error, "NATS did not give a message of #{stream}: #{described(error)}"}

      {:ok, %{"message" => %{"seq" => seq, "subject" => subject} = message}} ->
        {:ok,
         %{
           "seq" => seq,
           "subject" => subject,
           "time" => message["time"],
           "data" => decoded(message["data"]),
           "headers" => headers(decoded(message["hdrs"]))
         }}

      {:ok, _reply} ->
        {:error, "NATS did not give a message of #{stream}: no message in its answer"}

      {:error, message} ->
        {:error, message}
    end
  end

  @doc "Deletes the message `seq` of `stream`; `:ok` also when it is gone."
  @spec delete_message(pid(), String.t(), pos_integer()) :: :ok | {:error, String.t()}
  def delete_message(connection, stream, seq) do
    body = Jason.encode!(%{"seq" => seq, "no_erase" => true})

    connection
    |> request("$JS.API.STREAM.MSG.DELETE.#{stream}", body)
    |> gone_or_done("NATS did not delete the message #{seq} of #{stream}")
  end

  @doc """
  Publishes `body` with `headers` on `subject`, and answers the sequence the stream that took it
  gave it; `{:error, message}` when no stream took it.
  """
  @spec publish(pid(), String.t(), binary(), [{String.t(), String.t()}]) ::
          {:ok, pos_integer()} | {:duplicate, pos_integer()} | {:error, String.t()}
  def publish(connection, subject, body, headers) do
    case reply(Connector.current().publish(connection, subject, body, headers, @timeout)) do
      {:ok, %{"error" => %{} = error}} ->
        {:error, "NATS did not keep a message on #{subject}: #{described(error)}"}

      # A message whose id the stream saw in its last 2 minutes is a repeat: it keeps nothing new.
      {:ok, %{"duplicate" => true, "seq" => seq}} when is_integer(seq) ->
        {:duplicate, seq}

      {:ok, %{"seq" => seq}} when is_integer(seq) ->
        {:ok, seq}

      {:ok, _reply} ->
        {:error, "NATS did not keep a message on #{subject}: no sequence in its answer"}

      {:error, message} ->
        {:error, message}
    end
  end

  defp decoded(nil), do: ""
  defp decoded(base64), do: Base.decode64!(base64)

  # NATS's header block: `NATS/1.0`, then a `Key: value` line each, as gnat sends them.
  defp headers(""), do: []

  defp headers(block) do
    block
    |> String.split("\r\n", trim: true)
    |> Enum.drop(1)
    |> Enum.flat_map(fn line ->
      case String.split(line, ":", parts: 2) do
        [key, value] -> [{String.trim(key), String.trim(value)}]
        _other -> []
      end
    end)
  end

  @doc "Deletes the consumer `name` of `stream`; `:ok` also when it is gone."
  @spec delete_consumer(pid(), String.t(), String.t()) :: :ok | {:error, String.t()}
  def delete_consumer(connection, stream, name) do
    connection
    |> request("$JS.API.CONSUMER.DELETE.#{stream}.#{name}", "")
    |> gone_or_done("NATS did not delete the consumer #{name} of #{stream}")
  end

  @doc """
  Sends `body` on `subject` over `connection` and answers the JSON object NATS replied, or a message
  a person reads when it did not answer one.
  """
  @spec request(atom() | pid(), String.t(), iodata()) :: {:ok, map()} | {:error, String.t()}
  def request(connection, subject, body),
    do: reply(Connector.current().request(connection, subject, body, @timeout))

  @doc """
  The JSON object in `answer`, what `c:Ehos.Operator.Nats.Connector.request/4` answered, or a message
  a person reads when it holds none.
  """
  @spec reply({:ok, binary()} | {:error, Connector.failure()}) ::
          {:ok, map()} | {:error, String.t()}
  def reply({:ok, body}) do
    case Jason.decode(body) do
      {:ok, %{} = reply} -> {:ok, reply}
      _ -> {:error, "NATS answered something that is not a JSON object"}
    end
  end

  def reply({:error, reason}), do: {:error, unanswered(reason)}

  @doc "What NATS said of a refusal, `error` being its `error` object or a reply holding one."
  @spec described(map()) :: String.t()
  def described(%{"error" => %{} = error}), do: described(error)
  def described(%{"description" => description}) when is_binary(description), do: description
  def described(_reply), do: "no reason given"

  @doc "A message a person reads for a request that got no reply."
  @spec unanswered(Connector.failure()) :: String.t()
  def unanswered(:timeout), do: "NATS did not answer within #{div(@timeout, 1000)} seconds"
  def unanswered(:not_connected), do: "the operator is not connected to NATS"
  def unanswered(:no_responders), do: "nothing in NATS answers the request"
  def unanswered(:refused), do: "NATS refused the request"
  def unanswered(:too_large), do: "the message is larger than NATS takes"

  @doc "Whether `message` says that NATS did not answer a request, rather than refused it."
  @spec unanswered?(String.t()) :: boolean()
  def unanswered?(message),
    do: message in Enum.map([:timeout, :not_connected, :refused], &unanswered/1)

  @doc """
  Whether `message` says that a message is too large for NATS to keep: larger than the server's
  `max_payload`, or than the stream's `max_msg_size`. No later try of the same message passes.
  """
  @spec too_large?(String.t()) :: boolean()
  def too_large?(message),
    do:
      String.ends_with?(message, unanswered(:too_large)) or
        message =~ ~r/message size exceeds maximum allowed/i

  # The server answers at most a page of names, and the offset of the next.
  defp names(connection, subject, key, what, taken) do
    body = Jason.encode!(%{"offset" => length(taken)})

    case Connector.current().request(connection, subject, body, @timeout) do
      {:error, :no_responders} -> {:error, :no_jetstream}
      answer -> page(reply(answer), connection, {subject, key, what}, taken)
    end
  end

  # A stream that is gone holds no consumers: the pass then finds it gone, and makes it again.
  defp page({:ok, %{"error" => %{"code" => 404}}}, _connection, _request, taken), do: {:ok, taken}

  defp page({:ok, %{"error" => %{} = error}}, _connection, {_subject, _key, what}, _taken),
    do: {:error, "NATS did not list #{what}: #{described(error)}"}

  defp page({:ok, reply}, connection, {subject, key, what}, taken) do
    found = taken ++ (Map.get(reply, key) || [])
    more? = found != taken and length(found) < (Map.get(reply, "total") || 0)
    if more?, do: names(connection, subject, key, what, found), else: {:ok, found}
  end

  defp page({:error, message}, _connection, _request, _taken), do: {:error, message}

  defp done({:ok, %{"error" => %{} = error}}, what), do: {:error, "#{what}: #{described(error)}"}
  defp done({:ok, reply}, _what), do: {:ok, reply}
  defp done({:error, message}, _what), do: {:error, message}

  defp ok({:ok, _reply}), do: :ok
  defp ok(failed), do: failed

  # D-226: each key of the metadata the request gave, with its value, in the configuration NATS
  # answered. NATS writes its own keys, `_nats.*`, again at each change. A request that gives none
  # needs none.
  defp with_metadata({:ok, reply}, %{"metadata" => %{} = given}, what) do
    kept = get_in(reply, ["config", "metadata"]) || %{}
    own = Enum.reject(given, fn {key, _value} -> String.starts_with?(key, "_nats.") end)

    if Enum.all?(own, fn {key, value} -> kept[key] == value end),
      do: :ok,
      else: {:error, "#{what} without its metadata: NATS 2.10 or later keeps it"}
  end

  defp with_metadata(reply, _config, _what), do: ok(reply)

  defp gone_or_done({:ok, %{"error" => %{"code" => 404}}}, _what), do: :ok
  defp gone_or_done(reply, what), do: ok(done(reply, what))
end
