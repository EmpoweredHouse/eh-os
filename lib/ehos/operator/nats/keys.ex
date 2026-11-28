defmodule Ehos.Operator.Nats.Keys do
  @moduledoc """
  The keys NATS trusts, which the operator alone holds (D-206), and the configuration of the server
  they make.

  The keys are three seeds, kept in the Secret `ehos-nats-keys` of the operator's namespace: the
  operator's identity, the operator's signing key, which signs every account, and the system
  account's, whose users administer the server. `ensure/3` makes them on the operator's first start
  and never replaces keys it finds, so a restart, an upgrade or a second replica keeps them.

  The server's configuration is the Secret `ehos-nats-config`, which the chart's server mounts and
  so waits for: the operator's JWT, the system account, and a resolver that keeps the accounts the
  operator pushes, with the system account's JWT already in it. NATS reads neither the operator nor
  the system account again on a reload, so when a configuration the server already has changes,
  `ensure/3` restarts the server's pods.

  The struct never shows its seeds when it is inspected, so a crash report does not print them.
  """

  alias Ehos.Operator.Kube
  alias Ehos.Operator.Nats.Jwt
  alias Ehos.Operator.Nats.Nkey

  @enforce_keys [:operator, :signing, :system_account]
  @derive {Inspect, only: []}
  defstruct @enforce_keys

  @typedoc "The three seeds."
  @type t :: %__MODULE__{operator: String.t(), signing: String.t(), system_account: String.t()}

  @keys_secret "ehos-nats-keys"
  @config_secret "ehos-nats-config"

  # Each seed under its key in the Secret, and the kind it must be.
  @fields [
    operator: {"operator.seed", :operator},
    signing: {"signing.seed", :operator},
    system_account: {"system-account.seed", :account}
  ]

  # The annotations that name the operator a configuration was written for; what it was written
  # from, its form, which a release that writes another one changes, and the three public keys,
  # leaving out its JWTs' times, so a start that writes the same configuration keeps it; and the
  # keys the server's pods were last started for, written only once they were.
  @written_for "ehos.empowered.house/nats-operator"
  @written_from "ehos.empowered.house/nats-config"
  @started_for "ehos.empowered.house/nats-started-for"
  @form 1

  # The pods of the chart's server: one, or three in a cluster.
  @server_pods ["ehos-nats-0", "ehos-nats-1", "ehos-nats-2"]

  # Where the server keeps the accounts pushed to it, on its volume.
  @resolver_dir "/data/resolver"

  @doc "The name of the Secret that holds the keys."
  @spec keys_secret() :: String.t()
  def keys_secret, do: @keys_secret

  @doc "The name of the Secret that holds the server's configuration."
  @spec config_secret() :: String.t()
  def config_secret, do: @config_secret

  @doc "Three new keys."
  @spec new() :: t()
  def new,
    do: %__MODULE__{
      operator: Nkey.new(:operator),
      signing: Nkey.new(:operator),
      system_account: Nkey.new(:account)
    }

  @doc """
  The keys in `namespace`, made and kept there first when there are none, with the server's
  configuration written for them; `now` is when its JWTs are issued. A Secret of keys that cannot
  be read is an error and is left as it is: replacing it would orphan every account signed with it.
  """
  @spec ensure(K8s.Conn.t(), String.t(), DateTime.t()) :: {:ok, t()} | {:error, String.t()}
  def ensure(conn, namespace, now) do
    with {:ok, keys} <- read_or_make(conn, namespace),
         :ok <- write_config(conn, namespace, keys, now) do
      {:ok, keys}
    end
  end

  @doc """
  The keys in `namespace`, read and never made: `{:error, message}` when there are none yet.
  """
  @spec read(K8s.Conn.t(), String.t()) :: {:ok, t()} | {:error, String.t()}
  def read(conn, namespace) do
    case Kube.current().get(conn, "v1", "Secret", namespace, @keys_secret) do
      {:ok, secret} ->
        from_secret(secret)

      {:error, reason} ->
        {:error, "cannot read #{@keys_secret}: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  @doc """
  The keys `secret` holds, each seed of the kind it must be, or why they cannot be read, which
  never quotes a value.
  """
  @spec from_secret(map()) :: {:ok, t()} | {:error, String.t()}
  def from_secret(secret) do
    data = Map.get(secret, "data") || %{}

    Enum.reduce_while(@fields, {:ok, %{}}, fn {field, {key, kind}}, {:ok, seeds} ->
      case seed(data, key, kind) do
        {:ok, seed} -> {:cont, {:ok, Map.put(seeds, field, seed)}}
        :error -> {:halt, {:error, "#{@keys_secret} holds no #{kind} key under #{key}"}}
      end
    end)
    |> then(fn
      {:ok, seeds} -> {:ok, struct!(__MODULE__, seeds)}
      error -> error
    end)
  end

  @doc "The Secret that keeps `keys` in `namespace`."
  @spec secret(t(), String.t()) :: map()
  def secret(%__MODULE__{} = keys, namespace) do
    %{
      "apiVersion" => "v1",
      "kind" => "Secret",
      "metadata" => %{"name" => @keys_secret, "namespace" => namespace, "labels" => labels()},
      "type" => "Opaque",
      "data" =>
        Map.new(@fields, fn {field, {key, _kind}} ->
          {key, Base.encode64(Map.fetch!(keys, field))}
        end)
    }
  end

  @doc """
  The Secret that holds the server's configuration for `keys` in `namespace`, its JWTs issued at
  `now`, annotated with the operator's public key, what it was written from, and `started_for`,
  the keys the server's pods last started for; by default, these keys.
  """
  @spec config(t(), String.t(), DateTime.t(), String.t() | nil) :: map()
  def config(%__MODULE__{} = keys, namespace, now, started_for \\ nil) do
    operator = Nkey.public_key(keys.operator)
    system_account = Nkey.public_key(keys.system_account)

    operator_jwt =
      Jwt.operator(keys.operator,
        name: "ehos",
        issued_at: now,
        signing_keys: [Nkey.public_key(keys.signing)],
        system_account: system_account
      )

    system_jwt = Jwt.account(keys.signing, system_account, name: "SYS", issued_at: now)

    %{
      "apiVersion" => "v1",
      "kind" => "Secret",
      "metadata" => %{
        "name" => @config_secret,
        "namespace" => namespace,
        "labels" => labels(),
        "annotations" => %{
          @written_for => operator,
          @written_from => written_from(keys),
          @started_for => started_for || trusted(keys)
        }
      },
      "type" => "Opaque",
      "data" => %{
        "operator.conf" =>
          Base.encode64("""
          # Written by the EHOS operator (D-206). Its keys are in #{@keys_secret}.
          operator: #{operator_jwt}
          system_account: #{system_account}
          resolver: {
            type: full
            dir: "#{@resolver_dir}"
            allow_delete: true
            interval: "2m"
            timeout: "5s"
          }
          resolver_preload: {
            #{system_account}: #{system_jwt}
          }
          """)
      }
    }
  end

  @doc """
  The seed of the account of the environment whose `EhosEnvironment` has the uid `environment_uid`
  (D-206), derived from the operator's signing key rather than kept: the same environment always
  has the same account, one made again under its name another, and the operator signs it and its
  users again after a restart or a lost volume. It changes with the signing key, which `ensure/3`
  never replaces.
  """
  @spec account(t(), String.t()) :: String.t()
  def account(%__MODULE__{signing: signing}, environment_uid) when is_binary(environment_uid) do
    raw = :crypto.mac(:hmac, :sha256, Nkey.raw(signing), "ehos-account:" <> environment_uid)
    Nkey.from_raw(:account, raw)
  end

  @doc """
  A user of the system account for the operator itself, with its seed: issued at each start and
  kept nowhere but in memory.
  """
  @spec operator_user(t(), DateTime.t()) :: %{seed: String.t(), jwt: String.t()}
  def operator_user(%__MODULE__{} = keys, now) do
    seed = Nkey.new(:user)

    %{
      seed: seed,
      jwt:
        Jwt.user(keys.system_account, Nkey.public_key(seed),
          name: "ehos-operator",
          issued_at: now
        )
    }
  end

  defp read_or_make(conn, namespace) do
    case Kube.current().get(conn, "v1", "Secret", namespace, @keys_secret) do
      {:ok, secret} ->
        from_secret(secret)

      {:error, :not_found} ->
        make(conn, namespace)

      {:error, reason} ->
        {:error, "cannot read #{@keys_secret}: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  # Another start may make them at the same moment: whichever is created first is kept.
  defp make(conn, namespace) do
    keys = new()

    case Kube.current().create(conn, secret(keys, namespace)) do
      :ok ->
        {:ok, keys}

      {:error, :already_exists} ->
        read(conn, namespace)

      {:error, reason} ->
        {:error, "cannot create #{@keys_secret}: #{Ehos.Cluster.describe(reason)}"}
    end
  end

  # Written again only when it was written from something else, so the server's mounted file does
  # not change at every start; a server not yet started reads it when it starts.
  defp write_config(conn, namespace, keys, now) do
    case read_config(conn, namespace) do
      {:ok, nil} -> apply_config(conn, config(keys, namespace, now))
      {:ok, current} -> keep_config(conn, namespace, keys, now, current)
      {:error, message} -> {:error, message}
    end
  end

  defp keep_config(conn, namespace, keys, now, current) do
    started_for = annotation(current, @started_for)

    with :ok <- rewrite_config(conn, namespace, keys, now, current, started_for),
         do: restart_if_behind(conn, namespace, keys, started_for)
  end

  defp rewrite_config(conn, namespace, keys, now, current, started_for) do
    if annotation(current, @written_from) == written_from(keys),
      do: :ok,
      else: apply_config(conn, config(keys, namespace, now, started_for))
  end

  # A change of form reaches the server through its reloader; a change of keys needs it started
  # again. Every pod at once: a peer that still trusts the old keys refuses the new ones.
  defp restart_if_behind(conn, namespace, keys, started_for) do
    trusted = trusted(keys)

    if started_for == trusted,
      do: :ok,
      else:
        with(:ok <- restart_server(conn, namespace), do: mark_started(conn, namespace, trusted))
  end

  defp mark_started(conn, namespace, trusted) do
    with {:ok, current} <- read_config(conn, namespace),
         :ok <-
           Kube.current().merge(conn, current, %{
             "metadata" => %{"annotations" => %{@started_for => trusted}}
           }) do
      :ok
    else
      {:error, reason} -> {:error, "cannot mark #{@config_secret}: #{describe(reason)}"}
    end
  end

  defp read_config(conn, namespace) do
    case Kube.current().get(conn, "v1", "Secret", namespace, @config_secret) do
      {:ok, config} -> {:ok, config}
      {:error, :not_found} -> {:ok, nil}
      {:error, reason} -> {:error, "cannot read #{@config_secret}: #{describe(reason)}"}
    end
  end

  defp annotation(object, key), do: get_in(object, ["metadata", "annotations", key])

  defp written_from(keys), do: digest([Integer.to_string(@form) | public_keys(keys)])

  # What the server trusts: its operator and its system account.
  defp trusted(keys),
    do: digest([Nkey.public_key(keys.operator), Nkey.public_key(keys.system_account)])

  defp public_keys(keys),
    do: Enum.map([keys.operator, keys.signing, keys.system_account], &Nkey.public_key/1)

  defp digest(parts),
    do: :crypto.hash(:sha256, Enum.join(parts, "\n")) |> Base.encode16(case: :lower)

  defp describe(message) when is_binary(message), do: message
  defp describe(reason), do: Ehos.Cluster.describe(reason)

  # Its StatefulSet starts each pod again, which reads the new file; a pod not there is fine.
  defp restart_server(conn, namespace) do
    Enum.reduce_while(@server_pods, :ok, fn pod, :ok ->
      case Kube.current().delete(conn, "v1", "Pod", namespace, pod) do
        result when result in [:ok, {:error, :not_found}] ->
          {:cont, :ok}

        {:error, reason} ->
          {:halt, {:error, "cannot restart #{pod}: #{Ehos.Cluster.describe(reason)}"}}
      end
    end)
  end

  defp apply_config(conn, config) do
    case Kube.current().apply(conn, config) do
      :ok -> :ok
      {:error, reason} -> {:error, "cannot write #{@config_secret}: #{describe(reason)}"}
    end
  end

  defp seed(data, key, kind) do
    with encoded when is_binary(encoded) <- Map.get(data, key),
         {:ok, seed} <- Base.decode64(encoded),
         {:ok, ^kind} <- Nkey.kind(seed) do
      {:ok, seed}
    else
      _ -> :error
    end
  end

  defp labels,
    do: %{
      "app.kubernetes.io/component" => "nats",
      "app.kubernetes.io/managed-by" => "ehos-operator"
    }
end
