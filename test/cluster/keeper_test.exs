defmodule Ehos.Cluster.KeeperTest do
  # D-171's Confirmation for the keeper, and D-178's, on the local cluster: the keeper ends a
  # session's connections at its time on the primary and on a standby, with the governance plane,
  # the operator and OpenBao scaled to nothing; with the keeper stopped, a connection that took its
  # group on, an open cursor, an open transaction and a connection whose role was dropped keep
  # what they had, and each is ended within the keeper's interval once it runs; it drops what an
  # ended session's role owns, reading no schema meanwhile; ehos_keeper signs in from the keeper's
  # pods alone; and the operator's account may write ehos_keeper in its shape alone.
  #
  # The binding is on the chart's instance `trial`, scaled to two pods for the module so a session
  # can reach a standby; `shared`, which most tests use, is left as it is. The EhosSessions are
  # written with the cluster's own access, as step 4's governance plane will write them. Each
  # session's connection is a psql in a client pod in ehos-data, held across statements; a
  # password reaches the pod on stdin, never in a command's arguments. Lines that start
  # `[keeper-3d]` are measurements for the step's issue (#1600).
  #
  # Not async: it stops the governance plane, the operator, OpenBao and the keeper for a while,
  # and scales `trial`. ExUnit runs the modules that are not async one at a time.
  use Ehos.ClusterCase, async: false

  alias Ehos.Dev.Cluster

  @moduletag :tmp_dir
  @moduletag evidence: "D-171"
  @moduletag timeout: :timer.minutes(30)

  @data "ehos-data"
  @instance "trial"
  @label "ehos.empowered.house/keeper-test"
  @client_label "ehos.empowered.house/keeper-test-client"
  # Every connection the test opens carries it, so the clean-up ends what a failure left.
  @application "keeper3d"
  @keeper ["-n", "ehos-data", "deployment/ehos-keeper"]
  # What a sweep needs at most: its interval, 5 s, and its waits, with room for a loaded cluster.
  @within 20

  # One statement as a role, from stdin: its name, its password and the statement, one line each.
  @psql_script """
  read -r user
  read -r PGPASSWORD
  read -r query
  export PGPASSWORD
  PGCONNECT_TIMEOUT=5 exec psql -X -w \
    "host=#{@instance}-rw user=$user dbname=apps sslmode=require application_name=#{@application}" \
    -v ON_ERROR_STOP=1 -tAc "$query"
  """

  # The keeper's certificate and key from stdin, in a directory of the client pod, then one sign-in
  # as ehos_keeper with them: pg_hba must refuse it from any pod but the keeper's.
  @keeper_sign_in_script ~S"""
  dir=$(mktemp -d)
  awk -v d="$dir" '/BEGIN .*PRIVATE KEY/ { k = 1 } { print > (k ? d "/tls.key" : d "/tls.crt") }'
  chmod 600 "$dir/tls.key"
  PGCONNECT_TIMEOUT=5 psql -X -w \
    "host=trial-rw user=ehos_keeper dbname=apps sslmode=require sslcert=$dir/tls.crt sslkey=$dir/tls.key" \
    -tAc 'SELECT current_user' 2>&1
  status=$?
  rm -rf "$dir"
  exit $status
  """

  # A psql of a role's in the client pod that runs in the pod's background and reads its
  # statements from a FIFO, which a `sleep` holds open so psql never reads its end. Each statement
  # is one short `kubectl exec` that writes it to the FIFO and waits for its answer in psql's
  # output file.
  @start_connection_script ~S"""
  read -r PGPASSWORD
  read -r dir
  read -r conninfo
  export PGPASSWORD
  mkdir -p "$dir"
  mkfifo "$dir/in"
  : > "$dir/out"
  setsid sleep infinity 3<>"$dir/in" </dev/null >/dev/null 2>&1 &
  echo $! > "$dir/holder"
  (
    PGCONNECT_TIMEOUT=5 setsid stdbuf -oL -eL psql -X -w -t -A "$conninfo" \
      < "$dir/in" > "$dir/out" 2>&1 &
    echo $! > "$dir/pid"
    wait $!
    echo $? > "$dir/exit"
  ) </dev/null >/dev/null 2>&1 &
  """

  # Writes one statement, from stdin's second line, to the connection in the first line's
  # directory, and prints its answer: what psql wrote after it until a marker psql echoes. Exit 3
  # when psql ended first, 4 after 30 s.
  @statement_script ~S"""
  read -r dir
  read -r sql
  marker="__keeper_$RANDOM$RANDOM__"
  start=$(( $(wc -c < "$dir/out") + 1 ))
  if [ -e "$dir/exit" ]; then cat "$dir/out"; exit 3; fi
  printf '%s;\n%s\n' "$sql" "\\echo $marker" > "$dir/in"
  for _ in $(seq 1 600); do
    if tail -c +"$start" "$dir/out" | grep -q "^$marker\$"; then
      tail -c +"$start" "$dir/out" | sed "/^$marker\$/,\$d"
      exit 0
    fi
    if [ -e "$dir/exit" ] || [ ! -d "$dir" ]; then
      tail -c +"$start" "$dir/out"
      exit 3
    fi
    sleep 0.05
  done
  tail -c +"$start" "$dir/out"
  exit 4
  """

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-keeper-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    suffix = random(8)
    environment = "cluster-test-keeper-#{suffix}"
    application = "tk#{suffix}"
    schema = "ehos_#{application}_#{String.replace(environment, "-", "_")}"
    ns = "ehos-env-#{environment}"
    client = "keeper-client-#{suffix}"

    image =
      kubectl!(["-n", @data, "get", "cluster", @instance, "-o", "jsonpath={.spec.imageName}"])
      |> last_line()

    context = %{
      suffix: suffix,
      environment: environment,
      application: application,
      schema: schema,
      table: "#{schema}.entries",
      client: client,
      image: image,
      dir: dir
    }

    on_exit(fn -> clean_up(context, ns) end)

    # Waited for, so that a failure here leaves the next module a healthy instance.
    on_exit(fn ->
      scale_instance(1)
      await_healthy(1)
    end)

    await_healthy(1)

    kubectl!(["-n", namespace(), "apply", "-f", write!(environment(environment), dir)])

    await("#{ns} was not made", 90, fn ->
      match?({_output, 0}, kubectl(["get", "namespace", ns]))
    end)

    deploy!(context)

    await("#{application} was not provisioned", 240, fn ->
      data_ready(context) == "Provisioned"
    end)

    available!(context)

    # The standby and the client pod only once the grants Job has run: on CI's one node, the
    # standby's CPU request left the Job unscheduled for minutes.
    scale_instance(2)
    create!(network_policies(context) ++ [relay_stand_in(client_pod(context))], dir)
    await_healthy(2)
    await("the client pod did not start", 180, fn -> pod_phase(client) == "Running" end)

    # D-194: a session's role signs in from the relay's pods alone, which the client stands in for.
    await_relay_address(@instance, client)
    # kube-router programs a new pod's rules a moment after it starts (G-23).
    Process.sleep(5_000)

    owner = {"#{schema}_owner", password!(ns, schema, "owner")}

    {output, status} =
      await_sql(
        context,
        owner,
        "CREATE TABLE #{context.table} (id bigserial PRIMARY KEY, amount int); " <>
          "INSERT INTO #{context.table} (amount) SELECT g FROM generate_series(1, 10) g",
        60
      )

    assert status == 0, "the owner's first migration failed: #{output}"

    await_keeper!()
    Map.put(context, :standby, standby!())
  end

  @tag evidence: "D-178"
  test "a session's connections on the primary and on a standby end at its time, with the governance plane, the operator and OpenBao stopped",
       context do
    # The session must outlive what comes before its end: its role applied, which waits for
    # CloudNativePG's next pass, up to 30 s (#1542); its first sign-in and two connections, a few
    # seconds; and the platform's stop, which its pods' 30 s grace bounds. About 70 s at the worst
    # of each as measured; 150 s leaves as much again for a loaded runner, short of the bounds the
    # waits below allow (3 minutes), and a run reports how much it left. The test then waits out
    # the rest, so every second more is a second of each run.
    session = session(context, "read", in_seconds(150))
    create!([session.object], context.dir)
    await_applied!(context, session)

    {:ok, primary} = connect(context, session.login, "#{@instance}-rw")
    {:ok, standby} = connect(context, session.login, "#{@instance}-ro")
    assert q(standby, "SELECT pg_is_in_recovery()") == "ok: t"
    assert q(primary, "SELECT pg_is_in_recovery()") == "ok: f"

    # Read, and their restoration registered, before the first is scaled down.
    replicas = platform_replicas!()
    on_exit(fn -> start_platform!(replicas) end)
    stop_platform!(replicas)

    ends = session.object["spec"]["end"] |> DateTime.from_iso8601() |> elem(1)

    left = DateTime.diff(ends, DateTime.utc_now(), :millisecond)
    report("platform", "stopped #{left} ms before #{session.role}'s end")

    assert left > 0,
           "the governance plane, the operator and OpenBao took until after the session's end to stop"

    # One clock from the end for every connection, on the monotonic clock, taken before the
    # wait so that a late wake-up counts against the bound.
    since =
      System.monotonic_time(:millisecond) +
        DateTime.diff(ends, DateTime.utc_now(), :millisecond)

    wait_until(ends)

    for {where, waited} <- await_ended!(%{primary: primary, standby: standby}, since) do
      report("at its time", "#{session.role} on the #{where}: ended #{waited} ms after its end")
    end

    for pod <- instance_pods() do
      assert superuser!(pod, backends_of(session.role)) == "0"
    end

    assert {output, status} = sql(context, session.login, "SELECT 1")
    assert status != 0, "#{session.role} signed in after its end: #{output}"
  end

  test "with the keeper stopped, a connection keeps what it took, and each is ended within the keeper's interval once it runs",
       context do
    # A session's role takes 3 connections at most: the plain one is another session's.
    session = session(context, "write", in_seconds(1800))
    other = session(context, "read", in_seconds(1800))
    create!([session.object, other.object], context.dir)
    await_applied!(context, session)
    await_applied!(context, other)

    keepers = replicas!(@keeper)
    on_exit(fn -> scale!(@keeper, keepers) end)
    scale!(@keeper, 0)
    await_no_pod!("app.kubernetes.io/component=keeper")

    conns =
      for {kind, login} <- [
            plain: other.login,
            set_role: session.login,
            cursor: session.login,
            transaction: session.login
          ],
          into: %{} do
        {:ok, conn} = connect(context, login, "#{@instance}-rw")
        {kind, conn}
      end

    assert q(conns.set_role, "SET ROLE #{context.schema}_write") == "ok: SET"
    assert q(conns.cursor, "BEGIN") == "ok: BEGIN"

    assert q(conns.cursor, "DECLARE held CURSOR FOR SELECT id FROM #{context.table} ORDER BY id") ==
             "ok: DECLARE CURSOR"

    assert q(conns.cursor, "FETCH 1 FROM held") =~ ~r/^ok: \d+$/
    assert q(conns.transaction, "BEGIN") == "ok: BEGIN"

    assert q(conns.transaction, "INSERT INTO #{context.table} (amount) VALUES (31)") ==
             "ok: INSERT 0 1"

    for ended <- [session, other], do: end_session(ended.name, DateTime.utc_now())

    for ended <- [session, other] do
      await("#{ended.role} was not dropped", 180, fn ->
        superuser!(
          "#{@instance}-1",
          "SELECT count(*) FROM pg_roles WHERE rolname = #{sql_literal(ended.role)}"
        ) == "0"
      end)
    end

    # D-171: what each kept with its role dropped and the keeper stopped.
    for {kind, statement} <- [
          plain: "SELECT count(*) FROM #{context.table}",
          set_role: "INSERT INTO #{context.table} (amount) VALUES (32)",
          cursor: "FETCH 1 FROM held",
          transaction: "SELECT count(*) FROM pg_locks WHERE pid = pg_backend_pid() AND granted"
        ] do
      report("keeper stopped", "#{kind}: #{statement}: #{q(conns[kind], statement)}")
    end

    refute q(conns.plain, "SELECT count(*) FROM #{context.table}") =~ ~r/^ok:/

    assert superuser!("#{@instance}-1", backends_of_gone_roles()) =~ ~r/^[1-9]/,
           "no backend of a role that is gone while the keeper was stopped"

    scale!(@keeper, keepers)
    started = await_keeper!()
    # One clock, from the keeper's connection to every pod, for every connection.
    since = System.monotonic_time(:millisecond)

    for {kind, waited} <- await_ended!(conns, since) do
      report(
        "keeper started",
        "#{kind}: ended #{waited} ms after the keeper connected, #{os_now() - started} ms after the keeper's pod was ready"
      )
    end

    assert superuser!("#{@instance}-1", backends_of_gone_roles()) == "0"
  end

  test "an ended session's role that set default privileges is dropped through the keeper, which reads no schema meanwhile",
       context do
    session = session(context, "read", in_seconds(1800))
    create!([session.object], context.dir)
    await_applied!(context, session)

    assert {output, 0} =
             sql(
               context,
               session.login,
               "ALTER DEFAULT PRIVILEGES GRANT SELECT ON TABLES TO PUBLIC"
             )

    report("owned", "#{session.role} sets default privileges for itself: #{last_line(output)}")

    ended_at = os_now()
    end_session(session.name, DateTime.utc_now())

    lent =
      await("ehos_keeper was not lent #{session.role}", 180, fn ->
        # Read only while PostgreSQL holds the membership, not only its object.
        superuser!(
          "#{@instance}-1",
          "SELECT has_schema_privilege('ehos_keeper', #{sql_literal(context.schema)}, 'USAGE') " <>
            "FROM pg_auth_members m JOIN pg_roles g ON g.oid = m.roleid " <>
            "JOIN pg_roles k ON k.oid = m.member " <>
            "WHERE g.rolname = #{sql_literal(session.role)} AND k.rolname = 'ehos_keeper'"
        )
        |> then(&if(&1 in ["t", "f"], do: &1))
      end)

    assert lent == "f", "ehos_keeper could use the schema while it was lent #{session.role}"

    await("#{session.role} was not dropped", 180, fn ->
      superuser!(
        "#{@instance}-1",
        "SELECT count(*) FROM pg_roles WHERE rolname = #{sql_literal(session.role)}"
      ) == "0"
    end)

    report("owned", "#{session.role}: dropped #{os_now() - ended_at} ms after its end was asked")

    await("ehos_keeper still names #{session.role}", 120, fn ->
      keeper_roles() == ["pg_signal_backend", "pg_use_reserved_connections"]
    end)
  end

  test "ehos_keeper reads no schema, holds only its two predefined roles, and signs in from no pod but the keeper's",
       context do
    assert superuser!(
             "#{@instance}-1",
             "SELECT rolcanlogin || ' ' || rolconnlimit || ' ' || (rolpassword IS NULL) || ' ' || " <>
               "rolsuper || rolcreaterole || rolcreatedb || rolreplication || rolbypassrls " <>
               "FROM pg_authid WHERE rolname = 'ehos_keeper'"
           ) == "true 3 true falsefalsefalsefalsefalse"

    assert superuser!(
             "#{@instance}-1",
             "SELECT string_agg(g.rolname, ',' ORDER BY g.rolname) FROM pg_auth_members m " <>
               "JOIN pg_roles g ON g.oid = m.roleid JOIN pg_roles r ON r.oid = m.member " <>
               "WHERE r.rolname = 'ehos_keeper'"
           ) == "pg_signal_backend,pg_use_reserved_connections"

    assert superuser!(
             "#{@instance}-1",
             "SELECT has_schema_privilege('ehos_keeper', #{sql_literal(context.schema)}, 'USAGE')"
           ) == "f"

    {output, _status} =
      superuser("#{@instance}-1", "SET ROLE ehos_keeper; SELECT count(*) FROM #{context.table}")

    assert output =~ "permission denied for schema"

    secret =
      kubectl_stdout!([
        "-n",
        @data,
        "get",
        "secret",
        "trial-ehos-keeper-client-cert",
        "-o",
        "json"
      ])
      |> Jason.decode!()

    pem = fn key -> secret["data"][key] |> Base.decode64!() end

    {output, status} =
      in_pod(context.client, @keeper_sign_in_script, pem.("tls.crt") <> pem.("tls.key"))

    report(
      "keeper sign-in",
      "from another pod, with the keeper's certificate: #{last_line(output)}"
    )

    assert status != 0
    assert output =~ ~s|pg_hba.conf rejects connection for host|
  end

  test "the operator's account writes ehos_keeper only in its shape, and never deletes it",
       context do
    operator = service_account("operator")
    keeper = keeper_role("nosuch", [])

    cases = [
      {"its shape", keeper},
      {"a schema's group",
       put_spec(keeper, "inRoles", base_roles() ++ ["#{context.schema}_read"])},
      {"an application's role",
       put_spec(keeper, "inRoles", base_roles() ++ ["#{context.schema}_app"])},
      {"two sessions' roles",
       put_spec(
         keeper,
         "inRoles",
         base_roles() ++ ["ehos_s_" <> random(20), "ehos_s_" <> random(20)]
       )},
      {"no pg_signal_backend", put_spec(keeper, "inRoles", ["pg_use_reserved_connections"])},
      {"no client certificate", put_spec(keeper, "clientCertificate", %{"enabled" => false})},
      {"a password",
       keeper
       |> put_spec("disablePassword", false)
       |> put_spec("passwordSecret", %{"name" => "ehos-role-nosuch"})},
      {"more connections", put_spec(keeper, "connectionLimit", 10)},
      {"dropped with its object", put_spec(keeper, "databaseRoleReclaimPolicy", "delete")},
      {"a second object", put_in(keeper, ["metadata", "name"], "nosuch-ehos-keeper-2")},
      {"an application's role with a certificate",
       keeper
       |> put_spec("name", "#{context.schema}_app")
       |> put_in(["metadata", "name"], "nosuch-ehos-keeper")}
    ]

    {whys, manifests} = Enum.unzip(cases)
    answers = Enum.zip(whys, create_each_as(operator, @data, manifests, context.dir))

    assert [{"its shape", :allowed} | refused] = answers

    for {why, answer} <- refused do
      assert {:denied, _message} = answer, "#{why}: #{inspect(answer)}"
    end

    assert {:denied, _message} =
             as(operator, [
               "-n",
               @data,
               "delete",
               "databaserole",
               "trial-ehos-keeper",
               "--dry-run=server"
             ])
  end

  ## What the test makes

  defp session(context, level, ends) do
    role = "ehos_s_" <> random(20)
    name = String.replace(role, "_", "-")
    password = random(32)

    object = %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosSession",
      "metadata" => %{
        "name" => name,
        "namespace" => namespace(),
        "labels" => %{@label => context.suffix}
      },
      "spec" => %{
        "application" => context.application,
        "environment" => context.environment,
        "level" => level,
        "role" => role,
        "verifier" => scram_verifier(password),
        "publicKey" => Base.encode64(:crypto.strong_rand_bytes(32)),
        "end" => iso(ends)
      }
    }

    %{name: name, role: role, login: {role, password}, object: object}
  end

  defp keeper_role(instance, extra) do
    %{
      "apiVersion" => "postgresql.cnpg.io/v1",
      "kind" => "DatabaseRole",
      "metadata" => %{
        "name" => "#{instance}-ehos-keeper",
        "namespace" => @data,
        "labels" => %{
          "app.kubernetes.io/managed-by" => "ehos-operator",
          "ehos.empowered.house/resource" => instance
        }
      },
      "spec" => %{
        "cluster" => %{"name" => instance},
        "name" => "ehos_keeper",
        "login" => true,
        "connectionLimit" => 3,
        "disablePassword" => true,
        "clientCertificate" => %{"enabled" => true},
        "inRoles" => base_roles() ++ extra,
        "databaseRoleReclaimPolicy" => "retain"
      }
    }
  end

  defp base_roles, do: ["pg_signal_backend", "pg_use_reserved_connections"]

  defp put_spec(role, key, value), do: put_in(role, ["spec", key], value)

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

  defp password!(ns, schema, role) do
    kubectl!([
      "-n",
      ns,
      "get",
      "secret",
      "ehos-role-" <> String.replace("#{schema}_#{role}", "_", "-"),
      "-o",
      "jsonpath={.data.password}"
    ])
    |> last_line()
    |> Base.decode64!()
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
          "name" => "ehos-keeper-test-#{context.suffix}-#{name}",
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
              "limits" => %{"memory" => "256Mi"}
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
    # Removed at once: the manifests hold verifiers.
    path = write!(%{"apiVersion" => "v1", "kind" => "List", "items" => List.wrap(manifests)}, dir)

    try do
      kubectl!(["create", "-f", path])
    after
      File.rm(path)
    end
  end

  ## The instance, the keeper and the platform

  defp scale_instance(instances) do
    kubectl!([
      "-n",
      @data,
      "patch",
      "cluster",
      @instance,
      "--type",
      "merge",
      "--patch",
      Jason.encode!(%{"spec" => %{"instances" => instances}})
    ])
  end

  # Healthy, with `instances` ready: CloudNativePG says it only once each replica has joined.
  defp await_healthy(instances) do
    await("#{@instance} was not healthy with #{instances} ready", 300, fn ->
      kubectl!([
        "-n",
        @data,
        "get",
        "cluster",
        @instance,
        "-o",
        "jsonpath={.status.phase}/{.status.readyInstances}"
      ])
      |> last_line() == "Cluster in healthy state/#{instances}"
    end)
  end

  defp standby! do
    primary =
      kubectl!([
        "-n",
        @data,
        "get",
        "cluster",
        @instance,
        "-o",
        "jsonpath={.status.currentPrimary}"
      ])
      |> last_line()

    kubectl!([
      "-n",
      @data,
      "get",
      "cluster",
      @instance,
      "-o",
      "jsonpath={.status.instanceNames[*]}"
    ])
    |> last_line()
    |> String.split(" ", trim: true)
    |> Enum.find(&(&1 != primary))
  end

  # Every pod of the instance, the primary among them, whichever it is.
  defp instance_pods do
    pods =
      kubectl!([
        "-n",
        @data,
        "get",
        "cluster",
        @instance,
        "-o",
        "jsonpath={.status.instanceNames[*]}"
      ])
      |> last_line()
      |> String.split(" ", trim: true)

    assert pods != [], "#{@instance} names no pod"
    pods
  end

  # The keeper's pod ready, its role applied with its certificate issued, and a connection from
  # its pod on every pod of the instance: then it sweeps. A new pod's address reaches pg_hba only
  # once CloudNativePG writes it there, so the wait is reported. Answers when the pod was found
  # ready.
  defp await_keeper! do
    kubectl!(["rollout", "status", "--timeout=5m" | @keeper])
    ready = os_now()

    await("trial-ehos-keeper was not applied", 120, fn ->
      kubectl!([
        "-n",
        @data,
        "get",
        "databaserole",
        "trial-ehos-keeper",
        "-o",
        "jsonpath={.status.applied}"
      ])
      |> last_line() == "true"
    end)

    # A pod being stopped is still Running: only the pods that stay count.
    addresses =
      kubectl_stdout!([
        "-n",
        @data,
        "get",
        "pods",
        "-l",
        "app.kubernetes.io/component=keeper",
        "--field-selector=status.phase=Running",
        "-o",
        "json"
      ])
      |> Jason.decode!()
      |> Map.fetch!("items")
      |> Enum.reject(&get_in(&1, ["metadata", "deletionTimestamp"]))
      |> Enum.map(&get_in(&1, ["status", "podIP"]))

    assert addresses != [], "no keeper pod is running"

    for pod <- instance_pods() do
      await("the keeper holds no connection to #{pod}", 180, fn ->
        superuser!(
          pod,
          "SELECT count(*) FROM pg_stat_activity WHERE usename = 'ehos_keeper' " <>
            "AND host(client_addr) IN (#{Enum.map_join(addresses, ", ", &sql_literal/1)})"
        ) != "0"
      end)

      report("keeper", "connected to #{pod} #{os_now() - ready} ms after its pod was ready")
    end

    ready
  end

  defp keeper_roles do
    kubectl!([
      "-n",
      @data,
      "get",
      "databaserole",
      "trial-ehos-keeper",
      "-o",
      "jsonpath={.spec.inRoles[*]}"
    ])
    |> last_line()
    |> String.split(" ", trim: true)
  end

  # Each of the governance plane, the operator and OpenBao, by its replicas before.
  defp platform_replicas! do
    for component <- ["governance", "operator", "openbao"],
        target = component_deployment(component),
        into: %{},
        do: {component, replicas!(target)}
  end

  defp stop_platform!(replicas) do
    for component <- Map.keys(replicas), do: scale!(component_deployment(component), 0)

    for component <- Map.keys(replicas),
        do: await_no_pod!("app.kubernetes.io/component=#{component}", namespace())

    report("platform", "stopped: #{Enum.join(Map.keys(replicas), ", ")}")
  end

  defp start_platform!(replicas) do
    for {component, count} <- replicas, do: scale!(component_deployment(component), count)

    for {component, _count} <- replicas,
        do: kubectl!(["rollout", "status", "--timeout=5m" | component_deployment(component)])
  end

  # The Deployment of `component` in ehos-system; OpenBao's is there only with secrets on.
  defp component_deployment(component) do
    name =
      kubectl!([
        "-n",
        namespace(),
        "get",
        "deployment",
        "-l",
        "app.kubernetes.io/component=#{component}",
        "-o",
        "jsonpath={.items[*].metadata.name}"
      ])
      |> last_line()

    if name != "", do: ["-n", namespace(), "deployment/#{name}"]
  end

  defp replicas!(target),
    do:
      kubectl!(["get", "-o", "jsonpath={.spec.replicas}" | target])
      |> last_line()
      |> String.to_integer()

  defp scale!(target, count), do: kubectl!(["scale", "--replicas=#{count}" | target])

  defp await_no_pod!(selector, ns \\ @data) do
    kubectl!([
      "-n",
      ns,
      "wait",
      "--for=delete",
      "pod",
      "-l",
      selector,
      "--timeout=3m"
    ])
  end

  ## Reading what the operator says

  defp await_applied!(context, session) do
    await("#{session.role} was not applied", 120, fn ->
      condition(session.name, "RoleApplied") == "True"
    end)

    {output, status} = await_sql(context, session.login, "SELECT 1", 60)
    assert status == 0, "#{session.role} did not sign in: #{output}"
  end

  defp condition(name, type) do
    {output, _status} =
      kubectl([
        "-n",
        namespace(),
        "get",
        "ehossession",
        name,
        "-o",
        ~s|jsonpath={.status.conditions[?(@.type=="#{type}")].status}|
      ])

    last_line(output)
  end

  defp end_session(name, at) do
    kubectl!([
      "-n",
      namespace(),
      "patch",
      "ehossession",
      name,
      "--type=merge",
      "-p",
      Jason.encode!(%{"spec" => %{"end" => iso(at)}})
    ])
  end

  ## psql in the client pod, and the instance's superuser

  defp sql(context, {name, password}, query),
    do: in_pod(context.client, @psql_script, Enum.join([name, password, query], "\n") <> "\n")

  defp await_sql(context, login, query, seconds) do
    deadline = os_now() + :timer.seconds(seconds)

    Stream.repeatedly(fn -> sql(context, login, query) end)
    |> Enum.find(fn {_output, status} ->
      status == 0 or os_now() > deadline or (Process.sleep(500) && false)
    end)
  end

  defp connect(context, {name, password}, host) do
    conn = %{
      pod: context.client,
      dir: "/tmp/keeper-connections/#{System.unique_integer([:positive])}"
    }

    conninfo =
      "host=#{host} user=#{name} dbname=apps sslmode=require application_name=#{@application}"

    {output, status} =
      in_pod(
        conn.pod,
        @start_connection_script,
        Enum.join([password, conn.dir, conninfo], "\n") <> "\n"
      )

    on_exit(fn -> disconnect(conn) end)

    # Its backend, by pid and start, which no other backend on any pod shares.
    with {0, "ok: ready"} <- {status, q(conn, "SELECT 'ready'")},
         "ok: " <> backend <-
           q(
             conn,
             "SELECT pg_backend_pid() || ' ' || extract(epoch FROM backend_start) " <>
               "FROM pg_stat_activity WHERE pid = pg_backend_pid()"
           ) do
      {:ok, Map.put(conn, :backend, backend)}
    else
      {_status, answer} -> {:error, "#{answer} #{output}"}
      answer -> {:error, answer}
    end
  end

  defp disconnect(%{pod: pod, dir: dir}) do
    in_pod(
      pod,
      ~s|read -r dir; kill "$(cat "$dir/pid")" "$(cat "$dir/holder")" 2>/dev/null; rm -rf "$dir"|,
      dir <> "\n"
    )

    :ok
  end

  # Runs `statement` over the held connection, and answers `ok: <rows, / between lines>`, the
  # error PostgreSQL gave, or how psql ended.
  defp q(%{pod: pod, dir: dir}, statement) do
    {output, status} = in_pod(pod, @statement_script, "#{dir}\n#{statement}\n", 60)
    lines = String.split(output, "\n", trim: true)

    case {status, Enum.find_value(lines, &Regex.run(~r/(ERROR|FATAL):.*/, &1))} do
      {0, nil} -> "ok: " <> Enum.join(lines, " / ")
      {0, [error | _groups]} -> error
      {3, _error} -> "psql ended: " <> Enum.join(lines, " / ")
      {other, _error} -> "exit #{other}: " <> Enum.join(lines, " / ")
    end
  end

  # Waits until each held connection's backend is gone from every pod of the instance: the keeper
  # ended it. Every pass asks each pod once for all the backends still open, so each is timed
  # from `since`, the monotonic moment the test's clock started, and not after the checks of the
  # others; each must be gone within @within seconds of it. Then each psql, asked a statement, no
  # longer answers one. Answers the milliseconds from `since` to when each was seen gone.
  defp await_ended!(conns, since) do
    ended = ended_by(conns, instance_pods(), since, %{})

    for {kind, conn} <- conns do
      answer = q(conn, "SELECT 1")
      refute answer =~ ~r/^ok:/, "the #{kind} connection's psql still answers: #{answer}"
    end

    ended
  end

  defp ended_by(open, _pods, _since, ended) when map_size(open) == 0, do: ended

  defp ended_by(open, pods, since, ended) do
    present = Enum.flat_map(pods, &present_backends(&1, open))
    now = System.monotonic_time(:millisecond) - since
    {gone, open} = Map.split_with(open, fn {_kind, conn} -> conn.backend not in present end)

    # Every time recorded passed this bound: one seen gone after it fails too.
    assert now <= :timer.seconds(@within),
           "not ended within #{@within} s: #{inspect(Map.keys(open))}, after #{now} ms"

    if gone == %{}, do: Process.sleep(500)

    ended_by(
      open,
      pods,
      since,
      Map.merge(ended, Map.new(gone, fn {kind, _conn} -> {kind, now} end))
    )
  end

  # The backends of `conns` that `pod` still runs, by pid and start.
  defp present_backends(pod, conns) do
    ids = Enum.map_join(conns, ", ", fn {_kind, conn} -> sql_literal(conn.backend) end)

    superuser!(
      pod,
      "SELECT coalesce(string_agg(b, ','), '') FROM unnest(ARRAY[#{ids}]::text[]) b " <>
        "WHERE b IN (SELECT pid || ' ' || extract(epoch FROM backend_start) FROM pg_stat_activity)"
    )
    |> String.split(",", trim: true)
  end

  # Runs `script` with bash in `pod` in ehos-data, its stdin `input`; kubectl is ended after
  # `seconds`, so a stalled exec does not hold the test.
  defp in_pod(pod, script, input, seconds \\ 300) do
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

  defp backends_of(role),
    do:
      "SELECT count(*) FROM pg_stat_activity a JOIN pg_roles r ON r.oid = a.usesysid " <>
        "WHERE r.rolname = #{sql_literal(role)}"

  defp backends_of_gone_roles,
    do:
      "SELECT count(*) FROM pg_stat_activity a WHERE a.backend_type = 'client backend' " <>
        "AND a.usesysid IS NOT NULL AND NOT EXISTS (SELECT 1 FROM pg_roles r WHERE r.oid = a.usesysid) " <>
        "AND a.application_name = #{sql_literal(@application)}"

  defp superuser!(pod, query) do
    kubectl_stdout!(
      ["-n", @data, "exec", pod, "-c", "postgres", "--"] ++
        ["psql", "-d", "apps", "-v", "ON_ERROR_STOP=1", "-tAc", query]
    )
    |> last_line()
  end

  defp superuser(pod, query) do
    kubectl(
      ["-n", @data, "exec", pod, "-c", "postgres", "--"] ++
        ["psql", "-d", "apps", "-c", query]
    )
  end

  # Everything the test made: its sessions, whose roles the operator ends, then what a failure
  # left, as the superuser, then the deployment, its environment and the binding's data.
  defp clean_up(context, ns) do
    selector = "#{@label}=#{context.suffix}"
    kubectl(["-n", namespace(), "delete", "ehossession", "-l", selector, "--wait=false"])
    kubectl(["-n", @data, "delete", "pod", context.client, "--wait=false", "--grace-period=1"])

    _gone =
      Enum.find(1..30, fn _try ->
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
        ) || (Process.sleep(2_000) && false)
      end)

    {names, _status} =
      kubectl_stdout_only(["-n", namespace(), "get", "ehossession", "-l", selector, "-o", "name"])

    for name <- String.split(names, "\n", trim: true) do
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

    superuser(
      "#{@instance}-1",
      "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE application_name = " <>
        sql_literal(@application)
    )

    kubectl([
      "-n",
      namespace(),
      "delete",
      "ehosdeployment",
      "#{context.application}-#{context.environment}"
    ])

    kubectl(["-n", @data, "delete", "networkpolicy", "-l", selector, "--wait=false"])
    kubectl(["-n", namespace(), "delete", "ehosenvironment", context.environment, "--wait=false"])
    drop_binding_data(context.schema, @instance)
    File.rm_rf!(context.dir)
    _ = ns
    :ok
  end

  defp kubectl_stdout_only(args) do
    {stdout, _stderr, status} = kubectl_stdout(args)
    {String.trim(stdout), status}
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

  defp wait_until(at) do
    case DateTime.diff(at, DateTime.utc_now(), :millisecond) do
      ms when ms > 0 -> Process.sleep(ms)
      _passed -> :ok
    end
  end

  defp report(topic, line), do: IO.puts("[keeper-3d] #{topic}: #{line}")

  defp iso(datetime), do: datetime |> DateTime.truncate(:second) |> DateTime.to_iso8601()
  defp in_seconds(n), do: DateTime.add(DateTime.utc_now(), n, :second)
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
