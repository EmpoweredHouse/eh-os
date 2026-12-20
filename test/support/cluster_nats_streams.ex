defmodule Ehos.ClusterNatsStreams do
  @moduledoc """
  What the cluster tests of an environment's streams and durable consumers share
  (test/cluster/nats_streams_test.exs, test/cluster/nats_recovery_test.exs): the deployments they
  write to the cluster, the grants of `clinic`'s subscription, and what they read of an account on
  the chart's NATS server, as a user of it, from the operator's own container.

  `billing` publishes `billing.invoice_issued.v1`; `clinic` subscribes to it with the engine
  consumer `clinic.records:inbox:invoices`, granted at the time `clinic_granted/1` is given. EHOS's
  image stands in for both applications: only their objects matter, not what their pods run.

  `await_seen/3` takes the test's context with its `environment`, for what a failed wait prints.
  Nothing here prints a credential: a failure message reaches CI's log.
  """

  use Boundary, top_level?: true, check: [out: false]

  import Ehos.ClusterCase
  import ExUnit.Assertions, only: [flunk: 1]

  @invoices "billing.invoice_issued.v1"
  @clinic "clinic.records:inbox:invoices"

  # Run in the operator's container with `bin/ehos eval`, as the operator: as a user of the account
  # of the environment whose uid is ENVIRONMENT_UID, that may publish on billing's stream, it
  # publishes three invoices, each acknowledged by the stream.
  @publish """
  {:ok, _apps} = Application.ensure_all_started(:gnat)
  {:ok, conn} = Ehos.Cluster.Client.current().connect(:service_account)
  namespace = System.fetch_env!("BONNY_POD_NAMESPACE")
  {:ok, settings} = Ehos.Operator.Nats.Settings.from_env(System.get_env())
  {:ok, keys} = Ehos.Operator.Nats.Keys.read(conn, namespace)
  {:ok, ca} = Ehos.Operator.Nats.ca(conn, namespace)
  account = Ehos.Operator.Nats.Keys.account(keys, "ENVIRONMENT_UID")
  alias Ehos.Operator.Nats.{Jwt, Nkey}

  seed = Nkey.new(:user)
  inbox = "_INBOX." <> Nkey.public_key(seed) <> "."
  now = DateTime.utc_now()

  jwt =
    Jwt.user(account, Nkey.public_key(seed),
      name: "cluster-test-publisher",
      issued_at: now,
      expires_at: DateTime.add(now, 5, :minute),
      publish: ["billing.>"],
      subscribe: [inbox <> ">"]
    )

  user =
    settings
    |> Ehos.Operator.Nats.connection_settings(ca, %{seed: seed, jwt: jwt})
    |> Map.merge(%{no_responders: true, inbox_prefix: inbox})

  {:ok, connection} = Ehos.Operator.Nats.Connector.current().connect(user)

  for n <- 1..3 do
    {:ok, %{body: body}} = Gnat.request(connection, "#{@invoices}", ~s({"n":\#{n}}))
    %{"stream" => "billing"} = Jason.decode!(body)
  end

  IO.puts("NATS_PUBLISHED 3")
  """

  # Run as `@publish` is, as a user of the account: what the durable consumer CONSUMER_NAME of
  # billing's stream has not delivered, and the grant's time its metadata names.
  @consumer """
  {:ok, _apps} = Application.ensure_all_started(:gnat)
  {:ok, conn} = Ehos.Cluster.Client.current().connect(:service_account)
  namespace = System.fetch_env!("BONNY_POD_NAMESPACE")
  {:ok, settings} = Ehos.Operator.Nats.Settings.from_env(System.get_env())
  {:ok, keys} = Ehos.Operator.Nats.Keys.read(conn, namespace)
  {:ok, ca} = Ehos.Operator.Nats.ca(conn, namespace)
  account = Ehos.Operator.Nats.Keys.account(keys, "ENVIRONMENT_UID")
  alias Ehos.Operator.Nats.JetStream

  JetStream.as_account(settings, ca, account, DateTime.utc_now(), "cluster-test", fn connection ->
    case JetStream.consumer_info(connection, "billing", "CONSUMER_NAME") do
      {:ok, %{"num_pending" => pending} = info} ->
        granted = get_in(info, ["config", "metadata", "ehos_granted"])
        IO.puts("NATS_CONSUMER \#{pending} \#{granted}")

      other ->
        IO.puts("NATS_CONSUMER \#{inspect(other)}")
    end
  end)
  # A refused connection answers an error and prints nothing: said as what was seen, so the wait
  # goes on and its end shows it.
  |> case do
    {:error, reason} -> IO.puts("NATS_REFUSED \#{reason}")
    _done -> :ok
  end
  """

  # Run as `@consumer` is: where NATS starts the durable consumer CONSUMER_NAME of billing's stream,
  # its deliver policy and its start time in whole seconds (D-231).
  @consumer_start """
  {:ok, _apps} = Application.ensure_all_started(:gnat)
  {:ok, conn} = Ehos.Cluster.Client.current().connect(:service_account)
  namespace = System.fetch_env!("BONNY_POD_NAMESPACE")
  {:ok, settings} = Ehos.Operator.Nats.Settings.from_env(System.get_env())
  {:ok, keys} = Ehos.Operator.Nats.Keys.read(conn, namespace)
  {:ok, ca} = Ehos.Operator.Nats.ca(conn, namespace)
  account = Ehos.Operator.Nats.Keys.account(keys, "ENVIRONMENT_UID")
  alias Ehos.Operator.Nats.JetStream

  JetStream.as_account(settings, ca, account, DateTime.utc_now(), "cluster-test", fn connection ->
    with {:ok, %{"config" => config}} <-
           JetStream.consumer_info(connection, "billing", "CONSUMER_NAME"),
         {:ok, start, _offset} <- DateTime.from_iso8601(config["opt_start_time"] || "") do
      start = start |> DateTime.truncate(:second) |> DateTime.to_iso8601()
      IO.puts("NATS_START \#{config["deliver_policy"]} \#{start}")
    else
      other -> IO.puts("NATS_START \#{inspect(other)}")
    end
  end)
  # A refused connection answers an error and prints nothing: said as what was seen, so the wait
  # goes on and its end shows it.
  |> case do
    {:error, reason} -> IO.puts("NATS_REFUSED \#{reason}")
    _done -> :ok
  end
  """

  @doc "The event `billing` publishes and `clinic` subscribes to."
  @spec invoices() :: String.t()
  def invoices, do: @invoices

  @doc "`clinic`'s engine consumer of `invoices/0`."
  @spec clinic() :: String.t()
  def clinic, do: @clinic

  @doc "Publishes three invoices as a user of the account of the environment whose uid is `uid`."
  @spec publish(String.t()) :: String.t()
  def publish(uid), do: @publish |> String.replace("ENVIRONMENT_UID", uid) |> operator_eval!()

  @doc """
  What billing's durable consumer `consumer` has not delivered and the grant's time it names, as
  `NATS_CONSUMER <pending> <time>`, or `:slow` for a read the API server was too slow for.
  """
  @spec consumer_seen(String.t(), String.t()) :: String.t() | :slow
  def consumer_seen(uid, consumer), do: read_consumer(@consumer, uid, consumer)

  @doc """
  Where NATS starts billing's durable consumer `consumer`, as
  `NATS_START <deliver policy> <start time>`, or `:slow`.
  """
  @spec consumer_start(String.t(), String.t()) :: String.t() | :slow
  def consumer_start(uid, consumer), do: read_consumer(@consumer_start, uid, consumer)

  defp read_consumer(script, uid, consumer) do
    script =
      script
      |> String.replace("ENVIRONMENT_UID", uid)
      |> String.replace("CONSUMER_NAME", consumer)

    case operator_read(script) do
      {:ok, stdout} -> last_line(stdout)
      :slow -> :slow
    end
  end

  @doc """
  Waits 180 s for `look` to answer `{true, seen}`, and fails with what it saw last, then the
  environment's conditions and the operator's last log lines, with any seed or JWT cut out. A
  deadline, not a count of looks: a slow read takes many seconds. A look that starts before the
  deadline ends after it, by its own bounded retries.
  """
  @spec await_seen(String.t(), %{environment: String.t()}, (-> {boolean(), term()})) :: true
  def await_seen(what, c, look),
    do: seen_by(what, c, look, System.monotonic_time(:second) + 180)

  defp seen_by(what, c, look, deadline) do
    case look.() do
      {true, _seen} ->
        true

      {false, seen} ->
        if System.monotonic_time(:second) >= deadline,
          do: flunk("#{what} within 180 s; last seen: #{inspect(seen)}\n" <> diagnosis(c))

        Process.sleep(1_000)
        seen_by(what, c, look, deadline)
    end
  end

  defp diagnosis(c) do
    conditions =
      read(
        ["-n", namespace(), "get", "ehosenvironment", c.environment] ++
          ["-o", "jsonpath={.status.conditions}"]
      )

    logs =
      read(
        ["-n", namespace(), "logs", "deploy/ehos-operator", "--container", "operator"] ++
          ["--tail=40"]
      )

    "conditions: #{conditions}\noperator's last 40 lines:\n#{redacted(logs)}"
  end

  @doc """
  What kubectl answers `args`, best effort: a failed read says its exit status and kubectl's
  error, so that a wait goes past it and its failure says it.
  """
  @spec read([String.t()]) :: String.t()
  def read(args) do
    case kubectl_stdout(["--request-timeout=10s" | args]) do
      {stdout, _stderr, 0} -> stdout
      {_stdout, stderr, status} -> "unread (#{status}): #{String.trim(stderr)}"
    end
  end

  @doc "The value at the JSONPath `path` of `environment`, read as `read/1` reads."
  @spec status(String.t(), String.t()) :: String.t()
  def status(environment, path),
    do: read(["-n", namespace(), "get", "ehosenvironment", environment, "-o", "jsonpath=#{path}"])

  @doc "The status of `environment`'s condition `type`."
  @spec condition(String.t(), String.t()) :: String.t()
  def condition(environment, type),
    do: get(environment, ~s|{.status.conditions[?(@.type=="#{type}")].status}|)

  @doc "The uid of `environment`, which names its account on NATS."
  @spec uid(String.t()) :: String.t()
  def uid(environment), do: get(environment, "{.metadata.uid}")

  defp get(environment, path) do
    kubectl_stdout!([
      "-n",
      namespace(),
      "get",
      "ehosenvironment",
      environment,
      "-o",
      "jsonpath=#{path}"
    ])
  end

  @doc "The image the operator runs, which stands in for each application's."
  @spec ehos_image() :: String.t()
  def ehos_image do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "deployment",
      "ehos-operator",
      "-o",
      "jsonpath={.spec.template.spec.containers[0].image}"
    ])
    |> last_line()
  end

  @doc "An EhosDeployment of `application` in `environment`, with `events` in its spec."
  @spec deployment(String.t(), String.t(), String.t(), map()) :: map()
  def deployment(application, environment, image, events) do
    %{
      "apiVersion" => "#{Ehos.Cluster.group()}/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{
        "name" => "#{application}-#{environment}",
        "labels" => %{
          Ehos.Cluster.application_label() => application,
          Ehos.Cluster.environment_label() => environment
        }
      },
      "spec" =>
        Map.merge(
          %{
            "application" => application,
            "environment" => environment,
            "image" => image,
            "serves" => [%{"name" => "web", "port" => 4000, "public" => false}],
            "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"}
          },
          events
        )
    }
  end

  @doc "Now, `seconds` later, in whole seconds, as the governance plane writes a grant's time."
  @spec granted_now(integer()) :: String.t()
  def granted_now(seconds),
    do:
      DateTime.utc_now()
      |> DateTime.add(seconds + 1)
      |> DateTime.truncate(:second)
      |> DateTime.to_iso8601()

  @doc "`clinic`'s subscription to `invoices/0`, granted since `since`."
  @spec clinic_granted(String.t()) :: map()
  def clinic_granted(since),
    do: %{
      "subscribes" => [
        %{
          "name" => @invoices,
          "consumers" => [@clinic],
          "granted" => [%{"consumer" => @clinic, "since" => since}]
        }
      ]
    }
end
