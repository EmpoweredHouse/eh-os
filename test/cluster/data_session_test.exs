defmodule Ehos.Cluster.DataSessionTest do
  # D-177's two bounds, from the request to EHOS's API that opens a data session to its first
  # sign-in, on the local cluster: a session opened alone signs in within 2 seconds, and each of 50
  # opened together within 30 seconds. EHOS answers the request once the operator says the role is
  # applied (D-171), and the session ended through the API loses its sign-in. A refused request
  # writes no EhosSession.
  #
  # The people are ledger's readers in production, bound and given credentials in the governance
  # pod (test/support/cluster/data_session_people.exs). Each session's role signs in from a client
  # pod in ehos-data, outside the instance's pod, over TLS, through the instance's read-write
  # Service, with the password the test made and sent only as its verifier; the password reaches
  # the pod on stdin. Lines that start `[session-4]` are measurements for the step's issue
  # (#1606).
  #
  # Not async: its 50 sessions sign in to `shared` at once, as roles that are not an application's,
  # and its bounds are times that other tests' load would lengthen; it also counts every EhosSession
  # on ledger. In the load tier (D-183).
  use Ehos.ClusterCase, async: false, tier: :cluster_load

  alias Ehos.Dev.Cluster

  @moduletag :tmp_dir
  @moduletag evidence: "D-177"
  @moduletag timeout: :timer.minutes(15)

  @data "ehos-data"
  @instance "shared"
  @label "ehos.empowered.house/data-session-test"
  @client_label "ehos.empowered.house/data-session-test-client"
  # Every connection the test opens carries it, so the clean-up ends what a failure left.
  @application "datasession4"
  @at_once 50
  @alone_ms 2_000
  @together_ms 30_000
  # How long a test waits for the roles that came before it to settle before it measures.
  @settle_s 300

  # Signs in as the role on stdin's third line, with the password on its fourth, through the host
  # on its first, until it succeeds or the seconds on its second pass, and prints
  # `ok <epoch ms> <attempts>` or `timeout <epoch ms> <attempts> <last error>`. The seconds count
  # from when the role arrives, so a client may be started before it.
  @sign_in_script """
  read -r host
  read -r seconds
  echo ready
  read -r name
  read -r password
  deadline=$(( $(date +%s) + seconds ))
  n=0
  while :; do
    n=$((n + 1))
    if err=$(PGPASSWORD="$password" PGCONNECT_TIMEOUT=5 psql -X -w \
        "host=$host user=$name dbname=apps sslmode=require application_name=#{@application}" \
        -tAc 'SELECT 1' 2>&1 >/dev/null </dev/null); then
      echo "ok $(date +%s%3N) $n"
      exit 0
    fi
    if [ "$(date +%s)" -gt "$deadline" ]; then
      echo "timeout $(date +%s%3N) $n $(echo "$err" | tr '\\n' ' ')"
      exit 1
    fi
    sleep 0.05
  done
  """

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-data-session-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    suffix = random(8)
    client = "data-session-client-#{suffix}"

    _deployed = Ehos.FirstDeployment.deploy!()

    %{"readers" => readers, "stranger" => stranger} =
      governance_eval!("test/support/cluster/data_session_people.exs", "DATA_SESSION_PEOPLE",
        run: System.system_time(:microsecond),
        count: @at_once + 1
      )

    image =
      kubectl!(["-n", @data, "get", "cluster", @instance, "-o", "jsonpath={.spec.imageName}"])
      |> last_line()

    context = %{
      suffix: suffix,
      client: client,
      image: image,
      dir: dir,
      readers: readers,
      stranger: stranger,
      # Unlinked, so it outlives setup_all's process until the clean-up reads it.
      opened: elem(Agent.start(fn -> [] end), 1)
    }

    on_exit(fn -> clean_up(context) end)

    create!(network_policies(context) ++ [relay_stand_in(client_pod(context))], dir)
    await("the client pod did not start", 180, fn -> pod_phase(client) == "Running" end)

    # D-194: a session's role signs in from the relay's pods alone, which the client stands in for.
    await_relay_address(@instance, client)
    # kube-router programs a new pod's rules a moment after it starts (G-23).
    Process.sleep(5_000)

    context
  end

  test "a session opened alone signs in within 2 seconds, and its end through the API takes its sign-in",
       context do
    [token | _others] = context.readers
    password = random(32)

    # Alone: the burst of the other test, if it ran first, is ended and its objects gone, also
    # when that test failed before it ended them.
    end_opened(context)

    await("the other test's sessions were not all gone", 300, fn -> ledger_sessions() == [] end)
    settled = await_roles_settled(@instance, @settle_s)

    # The client is started before the request, waiting on its stdin for the role EHOS makes, so
    # what starting it costs is not counted.
    client = ready_client(context, 30)
    started = os_now()
    assert {201, %{"session" => session}} = open(context, token, password)
    answered = os_now()

    assert %{"state" => "open", "level" => "read", "application" => "ledger"} = session
    assert {:ok, signed_at, attempts} = signed_in(client, session["role"], password)

    report(
      "alone",
      "answered #{answered - started} ms, signed in #{signed_at - started} ms after the " <>
        "request (#{attempts} attempts); #{settled} s for #{@instance}'s roles to settle before"
    )

    assert signed_at - started <= @alone_ms,
           "the session signed in #{signed_at - started} ms after its request, past #{@alone_ms}"

    assert attempts == 1, "the first sign-in after EHOS answered was refused"

    assert {200, %{"session" => %{"state" => "ended"}}} =
             api(token, :delete, "/api/v1/sessions/#{session["id"]}")

    await("#{session["role"]} still signs in after its end", 120, fn ->
      case sign_in(context, session["role"], password, 1) do
        {:failed, output} -> flunk("the client pod could not try a sign-in: #{output}")
        result -> refused_sign_in?(result)
      end
    end)

    assert {200, %{"session" => %{"state" => "ended", "end_reason" => "ended"}}} =
             api(token, :get, "/api/v1/sessions/#{session["id"]}")
  end

  test "of 50 sessions opened together, each signs in within 30 seconds of its request",
       context do
    readers = context.readers |> Enum.drop(1) |> Enum.take(@at_once)
    # What D-177 bounds is the wait for these 50 roles, not for those a module before this one
    # ended, which CloudNativePG drops in turn with them (#1624).
    settled = await_roles_settled(@instance, @settle_s)
    unapplied = unapplied_roles(@instance)

    results =
      readers
      |> Task.async_stream(
        fn token ->
          password = random(32)
          started = os_now()
          {status, body} = open(context, token, password)
          answered = os_now()

          case body do
            %{"session" => %{"role" => role}} when status == 201 ->
              {outcome, at} = signed_at(sign_in(context, role, password, 60))

              %{
                status: status,
                answered: answered - started,
                signed: outcome == :ok && at - started
              }

            refused ->
              %{status: status, answered: answered - started, signed: false, refused: refused}
          end
        end,
        max_concurrency: @at_once,
        timeout: :timer.minutes(3),
        ordered: false
      )
      |> Enum.map(fn {:ok, result} -> result end)

    signed = for %{signed: ms} when is_integer(ms) <- results, do: ms
    answered = for %{answered: ms} <- results, do: ms

    report(
      "together",
      "#{@at_once} requests answered, ms: #{summary(answered)}; to the first sign-in, ms: " <>
        "#{summary(signed)}; past #{@together_ms} ms: #{Enum.count(signed, &(&1 > @together_ms))}; " <>
        "never signed in: #{@at_once - length(signed)}; #{settled} s for #{@instance}'s " <>
        "roles to settle before; not applied at the start: #{inspect(unapplied)}"
    )

    assert length(signed) == @at_once,
           "#{@at_once - length(signed)} sessions never signed in: " <>
             inspect(for %{signed: false} = result <- results, do: Map.delete(result, :signed))

    assert Enum.all?(signed, &(&1 <= @together_ms)),
           "sessions signed in past #{@together_ms} ms: #{inspect(Enum.filter(signed, &(&1 > @together_ms)))}"

    # Ended, so a session opened alone after this one is measured alone.
    end_opened(context)
  end

  defp end_opened(context) do
    for {token, id} <- Agent.get(context.opened, & &1),
        do: api(token, :delete, "/api/v1/sessions/#{id}")
  end

  test "a request refused writes no EhosSession", context do
    before = ledger_sessions()

    assert {403, %{"error" => "forbidden"}} = open(context, context.stranger, random(32))
    assert ledger_sessions() -- before == []
  end

  ## The API

  defp open(context, token, password) do
    body = %{
      "level" => "read",
      "verifier" => scram_verifier(password),
      "publicKey" => EhosTunnel.Key.public_key(EhosTunnel.Key.generate())
    }

    {status, answer} =
      api(token, :post, "/api/v1/applications/ledger/environments/production/sessions", body)

    with %{"session" => %{"id" => id}} <- answer,
         do: Agent.update(context.opened, &[{token, id} | &1])

    {status, answer}
  end

  # Never a bare match on the response: its error would print the token.
  defp api(token, method, path, body \\ nil) do
    opts = [
      method: method,
      headers: [{"authorization", "Bearer #{token}"}, {"content-type", "application/json"}],
      receive_timeout: 90_000,
      retry: false
    ]

    opts = if body, do: Keyword.put(opts, :body, Jason.encode!(body)), else: opts

    case request(path, opts) do
      {:ok, %Req.Response{status: status, body: body}} -> {status, body}
      {:error, exception} -> flunk("#{method} #{path} failed: #{Exception.message(exception)}")
    end
  end

  # The names of the EhosSessions on ledger, which only this test opens.
  defp ledger_sessions do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "ehossession",
      "-o",
      ~s|jsonpath={range .items[?(@.spec.application=="ledger")]}{.metadata.name}{"\\n"}{end}|
    ])
    |> String.split("\n", trim: true)
    |> Enum.sort()
  end

  ## The client pod

  defp sign_in(context, role, password, seconds) do
    input =
      Enum.join(["#{@instance}-rw", Integer.to_string(seconds), role, password], "\n") <> "\n"

    {output, _status} = in_pod(context.client, @sign_in_script, input, seconds + 30)

    # The script's own line, wherever kubectl puts its own after it: on the script's exit 1 it
    # adds "command terminated with exit code 1".
    case output
         |> String.split("\n", trim: true)
         |> Enum.find("", &result_line?/1)
         |> String.split(" ") do
      ["ok", at, attempts] ->
        {:ok, String.to_integer(at), String.to_integer(attempts)}

      ["timeout", at, attempts | error] ->
        {:timeout, String.to_integer(at), String.to_integer(attempts), Enum.join(error, " ")}

      # kubectl or the pod failed, which says nothing of the role: never taken for a refusal.
      _other ->
        {:failed, output}
    end
  end

  defp result_line?(line), do: String.starts_with?(line, ["ok ", "timeout "])

  # A client in the pod, its kubectl exec started and waiting for the role on its stdin.
  defp ready_client(context, seconds) do
    kubectl = System.find_executable("kubectl")

    port =
      Port.open({:spawn_executable, kubectl}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        args: [
          "--context",
          Cluster.context(cluster()),
          "-n",
          @data,
          "exec",
          "-i",
          context.client,
          "--",
          "bash",
          "-c",
          @sign_in_script
        ]
      ])

    Port.command(port, "#{@instance}-rw\n#{seconds}\n")
    # The script says it waits for the role once kubectl's exec is open.
    ready = collected_until(port, "", "ready\n", 60)
    assert ready =~ "ready\n", "the client pod's sign-in did not start: #{ready}"
    %{port: port, seconds: seconds}
  end

  defp signed_in(%{port: port, seconds: seconds}, role, password) do
    Port.command(port, "#{role}\n#{password}\n")
    output = collected(port, "", seconds + 30)

    case output
         |> String.split("\n", trim: true)
         |> Enum.find("", &result_line?/1)
         |> String.split(" ") do
      ["ok", at, attempts] -> {:ok, String.to_integer(at), String.to_integer(attempts)}
      _other -> {:failed, output}
    end
  end

  defp collected_until(port, output, marker, seconds) do
    if String.contains?(output, marker) do
      output
    else
      receive do
        {^port, {:data, data}} -> collected_until(port, output <> data, marker, seconds)
        {^port, {:exit_status, _status}} -> output
      after
        :timer.seconds(seconds) -> output
      end
    end
  end

  defp collected(port, output, seconds) do
    receive do
      {^port, {:data, data}} -> collected(port, output <> data, seconds)
      {^port, {:exit_status, _status}} -> output
    after
      :timer.seconds(seconds) ->
        Port.close(port)
        output
    end
  end

  # PostgreSQL refused the role itself: without its sign-in, or once it is dropped.
  defp refused_sign_in?({:timeout, _at, _attempts, error}),
    do:
      error =~
        ~r/not permitted to log in|password authentication failed|role "ehos_s_[a-z0-9]{20}" does not exist/

  defp refused_sign_in?(_result), do: false

  defp signed_at({:ok, at, _attempts}), do: {:ok, at}
  defp signed_at({:timeout, at, _attempts, _error}), do: {:timeout, at}
  defp signed_at({:failed, _output}), do: {:failed, nil}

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
          "name" => "ehos-data-session-test-#{context.suffix}-#{name}",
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

  defp create!(manifests, dir) do
    path = write!(%{"apiVersion" => "v1", "kind" => "List", "items" => List.wrap(manifests)}, dir)
    kubectl!(["create", "-f", path])
  end

  defp in_pod(pod, script, input, seconds) do
    local =
      ~s|printf '%s' "$INPUT" \| timeout #{seconds} kubectl --context #{Cluster.context(cluster())} | <>
        ~s|-n #{@data} exec -i #{pod} -- bash -c "$SCRIPT"|

    System.cmd("sh", ["-c", local],
      env: [{"INPUT", input}, {"SCRIPT", script}],
      stderr_to_stdout: true
    )
  end

  defp pod_phase(pod) do
    {output, _status} =
      kubectl(["-n", @data, "get", "pod", pod, "-o", "jsonpath={.status.phase}"])

    last_line(output)
  end

  # The sessions it opened, ended through the API, whose objects the governance plane deletes
  # once the operator has dropped their roles; then the client pod and its rules.
  defp clean_up(context) do
    for {token, id} <- Agent.get(context.opened, & &1),
        do:
          request("/api/v1/sessions/#{id}",
            method: :delete,
            retry: false,
            headers: [{"authorization", "Bearer #{token}"}]
          )

    kubectl(["-n", @data, "delete", "pod", context.client, "--wait=false", "--grace-period=1"])

    kubectl([
      "-n",
      @data,
      "delete",
      "networkpolicy",
      "-l",
      "#{@label}=#{context.suffix}",
      "--wait=false"
    ])

    File.rm_rf!(context.dir)
    Agent.stop(context.opened)
  end

  ## Small things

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

  defp summary([]), do: "none"

  defp summary(values) do
    sorted = Enum.sort(values)
    at = fn q -> Enum.at(sorted, min(length(sorted) - 1, trunc(q * length(sorted)))) end

    "n=#{length(sorted)} min=#{List.first(sorted)} median=#{at.(0.5)} p90=#{at.(0.9)} " <>
      "max=#{List.last(sorted)}"
  end

  defp report(topic, line), do: IO.puts("[session-4] #{topic}: #{line}")
  defp os_now, do: System.os_time(:millisecond)

  defp random(length),
    do:
      (length * 5)
      |> div(8)
      |> Kernel.+(1)
      |> :crypto.strong_rand_bytes()
      |> Base.encode32(case: :lower, padding: false)
      |> binary_part(0, length)
end
