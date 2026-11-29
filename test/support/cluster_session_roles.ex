defmodule Ehos.ClusterSessionRoles do
  @moduledoc """
  What the cluster tests of a session's role (D-171) make and share: an environment of their own
  with a deployment bound to the chart's instance `shared`, a client pod in ehos-data that reaches
  the instance's pods and nothing else and stands in for the data relay (D-194), EhosSessions written as the governance plane writes them,
  and the clean-up of all of it. test/cluster/session_role_test.exs and
  session_role_load_test.exs each make their own.

  Each session's password reaches the client pod on stdin, never in a command's arguments, and
  nothing here prints one: a failure message can reach CI's log.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import Ehos.ClusterCase
  import ExUnit.Callbacks, only: [on_exit: 1]

  alias Ehos.Dev.Cluster

  @data "ehos-data"
  @instance "shared"
  @label "ehos.empowered.house/session-test"
  @client_label "ehos.empowered.house/session-test-client"
  # Every connection a test opens carries it, so the clean-up ends what a failure left.
  @application "session3c"

  @doc "The namespace of the chart's PostgreSQL instances, where the client pod runs."
  @spec data_namespace() :: String.t()
  def data_namespace, do: @data

  @doc "The chart's instance the deployment is bound to."
  @spec instance() :: String.t()
  def instance, do: @instance

  @doc "The label every object a test makes carries, valued its run's suffix."
  @spec label() :: String.t()
  def label, do: @label

  @doc """
  The `application_name` every connection a test opens must carry, so that the clean-up ends
  what a failure left.
  """
  @spec connection_name() :: String.t()
  def connection_name, do: @application

  @doc """
  Makes what a module's tests share: an environment, written as the governance plane writes one,
  a deployment there bound to `shared` and said to be available, and the client pod with its
  network rules, running. Returns the context: the run's `suffix`, `environment`, `env_namespace`,
  `application`, `schema`, `client` (the pod), `image` (PostgreSQL's) and `dir`. Everything is
  removed when the module's tests end, whatever they left. Call it from `setup_all`.
  """
  @spec set_up!() :: map()
  def set_up! do
    dir = Path.join(System.tmp_dir!(), "ehos-session-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    suffix = random(8)
    environment = "cluster-test-session-#{suffix}"
    application = "ts#{suffix}"
    ns = "ehos-env-#{environment}"
    client = "session-client-#{suffix}"

    image =
      kubectl!(["-n", @data, "get", "cluster", @instance, "-o", "jsonpath={.spec.imageName}"])
      |> last_line()

    context = %{
      suffix: suffix,
      environment: environment,
      env_namespace: ns,
      application: application,
      schema: "ehos_#{application}_#{String.replace(environment, "-", "_")}",
      client: client,
      image: image,
      dir: dir
    }

    on_exit(fn -> clean_up(context) end)

    _ = kubectl!(["-n", namespace(), "apply", "-f", write!(environment(environment), dir)])

    await("#{ns} was not made", 90, fn ->
      match?({_output, 0}, kubectl(["get", "namespace", ns]))
    end)

    _ = deploy!(context)
    _ = create!(network_policies(context) ++ [relay_stand_in(client_pod(context))], dir)

    await("#{application} was not provisioned", 240, fn ->
      data_ready(context) == "Provisioned"
    end)

    _ = available!(context)

    # Each statement runs from the client pod.
    await("the client pod did not start", 180, fn -> pod_phase(client) == "Running" end)

    # D-194: a session's role signs in from the relay's pods alone, which the client stands in for.
    await_relay_address(@instance, client)
    # kube-router programs a new pod's rules a moment after it starts (G-23).
    Process.sleep(5_000)

    context
  end

  @doc """
  An EhosSession of `level` for the context's application, or `application:`, ending at `ends`,
  with a new role and password: its `name`, `role`, `verifier`, `login` (the role and its
  password) and `object`, not yet created.
  """
  @spec session(map(), String.t(), DateTime.t(), keyword()) :: map()
  def session(context, level, ends, opts \\ []) do
    role = "ehos_s_" <> random(20)
    name = String.replace(role, "_", "-")
    password = random(32)
    verifier = scram_verifier(password)

    object = %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosSession",
      "metadata" => %{
        "name" => name,
        "namespace" => namespace(),
        "labels" => %{@label => context.suffix}
      },
      "spec" => %{
        "application" => Keyword.get(opts, :application, context.application),
        "environment" => context.environment,
        "level" => level,
        "role" => role,
        "verifier" => verifier,
        "publicKey" => Base.encode64(:crypto.strong_rand_bytes(32)),
        "end" => iso(ends)
      }
    }

    %{name: name, role: role, verifier: verifier, login: {role, password}, object: object}
  end

  @doc "Creates `manifests` with the cluster's own access, as one List, its file removed at once."
  @spec create!(map() | [map()], Path.t()) :: String.t()
  def create!(manifests, dir) do
    # Removed at once: the manifests hold verifiers and passwords.
    path = write!(%{"apiVersion" => "v1", "kind" => "List", "items" => List.wrap(manifests)}, dir)

    try do
      kubectl!(["create", "-f", path])
    after
      File.rm(path)
    end
  end

  @doc """
  Runs `script` with bash in `pod` in ehos-data, its stdin `input`; kubectl is ended after
  `seconds`, so a stalled exec does not hold the test. Returns the output and the exit status.
  """
  @spec in_pod(String.t(), String.t(), String.t(), pos_integer()) :: {String.t(), integer()}
  def in_pod(pod, script, input, seconds \\ 300) do
    local =
      ~s|printf '%s' "$INPUT" \| timeout #{seconds} kubectl --context #{Cluster.context(cluster())} | <>
        ~s|-n #{@data} exec -i #{pod} -- bash -c "$SCRIPT"|

    System.cmd("sh", ["-c", local],
      env: [{"INPUT", input}, {"SCRIPT", script}],
      stderr_to_stdout: true
    )
  end

  @doc "Prints a measurement for the step's issue (#1590), on a line that starts `[session-3c]`."
  @spec report(String.t(), String.t()) :: :ok
  def report(topic, line), do: IO.puts("[session-3c] #{topic}: #{line}")

  @doc "`datetime` to the second, in ISO 8601, as a session's end is written."
  @spec iso(DateTime.t()) :: String.t()
  def iso(datetime), do: datetime |> DateTime.truncate(:second) |> DateTime.to_iso8601()

  @doc "The time `n` seconds from now."
  @spec in_seconds(integer()) :: DateTime.t()
  def in_seconds(n), do: DateTime.add(DateTime.utc_now(), n, :second)

  @doc "This machine's clock, in milliseconds."
  @spec os_now() :: integer()
  def os_now, do: System.os_time(:millisecond)

  @doc "`length` random characters of lowercase base32, which a role's or an object's name holds."
  @spec random(pos_integer()) :: String.t()
  def random(length),
    do:
      (length * 5)
      |> div(8)
      |> Kernel.+(1)
      |> :crypto.strong_rand_bytes()
      |> Base.encode32(case: :lower, padding: false)
      |> binary_part(0, length)

  defp deploy!(context) do
    manifest = %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{"name" => "#{context.application}-#{context.environment}"},
      "spec" => deployment_spec(context)
    }

    kubectl!(
      ["--as", service_account("governance"), "-n", namespace(), "apply", "-f"] ++
        [write!(manifest, context.dir)]
    )
  end

  defp deployment_spec(context) do
    %{
      "application" => context.application,
      "environment" => context.environment,
      "image" =>
        "ghcr.io/empoweredhouse/#{context.application}@sha256:" <> String.duplicate("a", 64),
      "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"},
      "data" => %{"resource" => @instance, "schema" => context.schema}
    }
  end

  # Its image never runs, so its spec never becomes available, and the operator refuses a session
  # while a deployment rolls out (D-149): the test says the spec is available, as a deployment
  # that ran would.
  defp available!(context) do
    kubectl!([
      "-n",
      namespace(),
      "patch",
      "ehosdeployment",
      "#{context.application}-#{context.environment}",
      "--subresource=status",
      "--type=merge",
      "-p",
      Jason.encode!(%{"status" => %{"lastAvailable" => deployment_spec(context)}})
    ])
  end

  defp data_ready(context) do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "ehosdeployment",
      "#{context.application}-#{context.environment}",
      "-o",
      ~s|jsonpath={.status.conditions[?(@.type=="DataReady")].reason}|
    ])
    |> last_line()
  end

  # The client pod reaches every instance's pods on 5432, and nothing else.
  defp network_policies(context) do
    clients = %{"matchLabels" => %{@client_label => context.suffix}}
    instances = %{"matchLabels" => %{"cnpg.io/podRole" => "instance"}}
    port = [%{"port" => 5432, "protocol" => "TCP"}]

    for {name, spec} <- [
          {"to-instances",
           %{
             "podSelector" => instances,
             "policyTypes" => ["Ingress"],
             "ingress" => [%{"from" => [%{"podSelector" => clients}], "ports" => port}]
           }},
          {"from-clients",
           %{
             "podSelector" => clients,
             "policyTypes" => ["Egress"],
             "egress" => [%{"to" => [%{"podSelector" => instances}], "ports" => port}]
           }}
        ] do
      %{
        "apiVersion" => "networking.k8s.io/v1",
        "kind" => "NetworkPolicy",
        "metadata" => %{
          "name" => "ehos-session-test-#{context.suffix}-#{name}",
          "namespace" => @data,
          "labels" => %{@label => context.suffix}
        },
        "spec" => spec
      }
    end
  end

  # PostgreSQL's image, restricted as ehos-data requires, with no service account's token.
  defp client_pod(context) do
    %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{
        "name" => context.client,
        "namespace" => @data,
        "labels" => %{@label => context.suffix, @client_label => context.suffix}
      },
      "spec" => %{
        "automountServiceAccountToken" => false,
        "restartPolicy" => "Never",
        "terminationGracePeriodSeconds" => 1,
        "securityContext" => %{
          "runAsNonRoot" => true,
          "runAsUser" => 26,
          "runAsGroup" => 26,
          "seccompProfile" => %{"type" => "RuntimeDefault"}
        },
        "containers" => [
          %{
            "name" => "client",
            "image" => context.image,
            "imagePullPolicy" => "IfNotPresent",
            "command" => ["sleep", "infinity"],
            "resources" => %{
              "requests" => %{"cpu" => "10m", "memory" => "64Mi"},
              "limits" => %{"memory" => "768Mi"}
            },
            "securityContext" => %{
              "allowPrivilegeEscalation" => false,
              "capabilities" => %{"drop" => ["ALL"]}
            }
          }
        ]
      }
    }
  end

  defp pod_phase(pod) do
    {output, _status} =
      kubectl(["-n", @data, "get", "pod", pod, "-o", "jsonpath={.status.phase}"])

    last_line(output)
  end

  # Everything a module's tests made: its sessions, whose roles the operator ends, then what a
  # failure left, as the superuser, then the deployment, its environment and the binding's data.
  defp clean_up(context) do
    selector = "#{@label}=#{context.suffix}"
    _ = kubectl(["-n", namespace(), "delete", "ehossession", "-l", selector, "--wait=false"])

    _ =
      kubectl(["-n", @data, "delete", "pod", context.client, "--wait=false", "--grace-period=1"])

    # Given a minute, then let go: a role the operator did not end is dropped below.
    await_gone = fn ->
      match?(
        {"", 0},
        kubectl_stdout_only([
          "-n",
          namespace(),
          "get",
          "ehossession",
          "-l",
          selector,
          "-o",
          "name"
        ])
      )
    end

    _gone =
      Enum.find(1..30, fn _try ->
        gone? = await_gone.()
        if not gone?, do: Process.sleep(2_000)
        gone?
      end)

    {names, _status} =
      kubectl_stdout_only(["-n", namespace(), "get", "ehossession", "-l", selector, "-o", "name"])

    for name <- String.split(names, "\n", trim: true) do
      _ =
        kubectl([
          "-n",
          namespace(),
          "patch",
          name,
          "--type=merge",
          "-p",
          ~s|{"metadata":{"finalizers":[]}}|
        ])
    end

    _ =
      kubectl(
        ["-n", @data, "exec", "#{@instance}-1", "-c", "postgres", "--"] ++
          [
            "psql",
            "-d",
            "apps",
            "-tAc",
            "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE application_name = " <>
              sql_literal(@application)
          ]
      )

    _ =
      kubectl([
        "-n",
        namespace(),
        "delete",
        "ehosdeployment",
        "#{context.application}-#{context.environment}"
      ])

    _ = kubectl(["-n", @data, "delete", "networkpolicy", "-l", selector, "--wait=false"])

    _ =
      kubectl([
        "-n",
        namespace(),
        "delete",
        "ehosenvironment",
        context.environment,
        "--wait=false"
      ])

    drop_binding_data(context.schema)
    _ = File.rm_rf!(context.dir)
    :ok
  end

  defp kubectl_stdout_only(args) do
    {stdout, _stderr, status} = kubectl_stdout(args)
    {String.trim(stdout), status}
  end

  # PostgreSQL's SCRAM-SHA-256 verifier (RFC 7677), as libpq's PQencryptPasswordConn writes it.
  defp scram_verifier(password) do
    salt = :crypto.strong_rand_bytes(16)
    iterations = 4096
    salted = :crypto.pbkdf2_hmac(:sha256, password, salt, iterations, 32)
    stored = :crypto.hash(:sha256, :crypto.mac(:hmac, :sha256, salted, "Client Key"))
    server = :crypto.mac(:hmac, :sha256, salted, "Server Key")

    "SCRAM-SHA-256$#{iterations}:#{Base.encode64(salt)}$" <>
      "#{Base.encode64(stored)}:#{Base.encode64(server)}"
  end
end
