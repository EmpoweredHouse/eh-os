defmodule Ehos.Cluster.SeedTest do
  # D-98's seed, on the local cluster: a deployment in an ephemeral environment whose spec carries
  # a seed runs it after the migration, from the application's own image, as the schema's owner,
  # with its template's profile, and its rows are in the environment's schema; the same spec in a
  # production environment is refused by the operator, and nothing of it is made.
  #
  # The deployments are written as the governance plane writes them, as its service account: the
  # cluster has one data resource, `shared`, which serves production, so the governance plane would
  # not bind an ephemeral environment to it (D-57). Which spec carries a seed is the governance
  # plane's decision, shown by test/ehos/deployment_decisions_test.exs; this shows what the
  # operator does with one. The image is `ehos-ledger`'s, by digest; its seed is a command the
  # release already runs, `eval`, as `/app/bin/migrate` does.
  #
  # Async: its environments, schemas and roles are its own. Its environments are written to the
  # cluster, not made through the governance plane, which counts ledger's ephemeral environments
  # (D-98) in its own database: it takes none of them. On `shared` it holds a migration's, a
  # seed's and one workload's connections, never all; the test that fills them is not async.
  use Ehos.ClusterCase, async: true

  alias Ehos.Dev.ServerCheck

  @moduletag evidence: "D-98"
  # The first test's waits give 660 tries, each a second and a read that can take seconds more,
  # and its report reads again: its own report must come before ExUnit's timeout.
  @moduletag timeout: :timer.minutes(15)

  @data "ehos-data"
  @instance "shared"
  @image ServerCheck.ledger_image()
  @profile "demo"

  # Idempotent, as a seed must be: run at every start, it adds its row once.
  @seed [
    "/app/bin/ledger",
    "eval",
    """
    Application.ensure_all_started(:ssl)
    Application.load(:ledger)
    # D-221: EHOS marks the seed run in this container; without the mark the seed fails.
    "true" = System.fetch_env!("EHOS_SEED_RUN")

    {:ok, _, _} =
      Ecto.Migrator.with_repo(Ledger.Repo, fn repo ->
        repo.query!("CREATE TABLE IF NOT EXISTS seeded (profile text PRIMARY KEY)")

        repo.query!("INSERT INTO seeded (profile) VALUES ($1) ON CONFLICT DO NOTHING", [
          System.fetch_env!("EHOS_SEED_PROFILE")
        ])
      end)
    """
  ]

  setup_all do
    require_pull_credential!(@image)
    dir = Path.join(System.tmp_dir!(), "ehos-seed-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    suffix = System.unique_integer([:positive])

    cases =
      for {type, prefix} <- [
            {"ephemeral", "cluster-test-seed"},
            {"production", "cluster-test-unseeded"}
          ] do
        environment = "#{prefix}-#{suffix}"

        %{
          type: type,
          environment: environment,
          schema: "ehos_ledger_#{String.replace(environment, "-", "_")}",
          deployment: "ledger-#{environment}"
        }
      end

    for c <- cases do
      manifest = put_in(environment(c.environment), ["spec", "type"], c.type)
      kubectl!(["-n", namespace(), "apply", "-f", write!(manifest, dir)])
    end

    # Asked, not waited for, as teardown_test.exs does: on_exit has a minute, and an ephemeral
    # deployment goes only once the operator has dropped its data (D-100). Its data is left to the
    # operator, whose reclaim Job logs in as the schema's owner: dropping the roles here first would
    # leave the Job unable to, and the deployment held by its finalizer. Production's deployment
    # was refused before any data was made; what a run that got further left is dropped.
    on_exit(fn ->
      for c <- cases do
        kubectl(["-n", namespace(), "delete", "ehosdeployment", c.deployment, "--wait=false"])
        kubectl(["-n", namespace(), "delete", "ehosenvironment", c.environment, "--wait=false"])
        if c.type == "production", do: drop_binding_data(c.schema)
      end

      File.rm_rf!(dir)
    end)

    for c <- cases do
      await("ehos-env-#{c.environment} was not made", 90, fn ->
        match?({_output, 0}, kubectl(["get", "namespace", "ehos-env-#{c.environment}"]))
      end)

      deploy!(c, dir)
    end

    [ephemeral, production] = cases
    %{ephemeral: ephemeral, production: production}
  end

  # As the governance plane writes it for an ephemeral environment (D-98), here in both.
  defp deploy!(c, dir) do
    manifest = %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{
        "name" => c.deployment,
        "labels" => %{
          "ehos.empowered.house/application" => "ledger",
          "ehos.empowered.house/environment" => c.environment
        }
      },
      "spec" => %{
        "application" => "ledger",
        "environment" => c.environment,
        "image" => @image,
        "serves" => [%{"name" => "web", "port" => 4000, "public" => false}],
        "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"},
        "migrate" => ["/app/bin/migrate"],
        "seed" => %{"command" => @seed, "profile" => @profile},
        "data" => %{"resource" => @instance, "schema" => c.schema, "reclaim" => "delete"}
      }
    }

    kubectl!([
      "--as",
      service_account("governance"),
      "-n",
      namespace(),
      "apply",
      "-f",
      write!(manifest, dir)
    ])
  end

  defp condition(c, type) do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "ehosdeployment",
      c.deployment,
      "-o",
      ~s|jsonpath={.status.conditions[?(@.type=="#{type}")].reason}|
    ])
    |> last_line()
  end

  # The seed's rows, asked as the instance's superuser inside its pod; nil while its table is not
  # there, or the instance cannot be asked, as it is awaited.
  defp seeded(c) do
    query =
      "SELECT CASE WHEN to_regclass('#{c.schema}.seeded') IS NULL THEN 'none' " <>
        "ELSE (SELECT string_agg(profile, ',') FROM #{c.schema}.seeded) END"

    case kubectl_stdout([
           "-n",
           @data,
           "exec",
           "#{@instance}-1",
           "-c",
           "postgres",
           "--",
           "psql",
           "-d",
           "apps",
           "-tAc",
           query
         ]) do
      {output, _stderr, 0} -> if last_line(output) == "none", do: nil, else: last_line(output)
      {_output, _stderr, _status} -> nil
    end
  end

  defp schemas(c), do: psql!("SELECT count(*) FROM pg_namespace WHERE nspname = '#{c.schema}'")

  @workload "ehos.empowered.house/application=ledger,app.kubernetes.io/component=workload"

  defp pods(c) do
    kubectl!(
      ["-n", "ehos-env-#{c.environment}", "get", "pods", "-l", @workload] ++
        ["-o", "jsonpath={.items[*].metadata.name}"]
    )
    |> last_line()
    |> String.split()
  end

  # Waits `bound` s until the one pod of the deployment that is not being deleted is a new one,
  # whose `seed` init container ended with 0. A deadline, not a count of looks: a look can take
  # 10 s. On a failure it says what it saw last, and the namespace's last events (#2271).
  defp await_seeded_again(c, old, bound),
    do: seeded_again_by(c, old, bound, System.monotonic_time(:second) + bound)

  defp seeded_again_by(c, old, bound, deadline) do
    seen = workload_pods(c)

    cond do
      seeded_again?(seen, old) ->
        true

      System.monotonic_time(:second) >= deadline ->
        flunk(
          "#{c.deployment} did not start again within #{bound} s; its Ready condition: " <>
            "#{ready(c)}\nthe pods last seen, #{old} deleted:\n#{inspect(seen, pretty: true)}\n" <>
            seed_logs(c, seen) <> "the namespace's last events:\n" <> events(c)
        )

      true ->
        Process.sleep(1_000)
        seeded_again_by(c, old, bound, deadline)
    end
  end

  defp seeded_again?({:ok, pods}, old) do
    match?(
      [%{name: name, seed: %{"state" => %{"terminated" => %{"exitCode" => 0}}}}] when name != old,
      Enum.reject(pods, & &1.deleting)
    )
  end

  defp seeded_again?({:unread, _why}, _old), do: false

  # Each workload pod: its name, its phase, whether it is being deleted, and the state of its
  # `seed` init container. A read that fails says why, and the wait goes on.
  defp workload_pods(c) do
    args =
      ["--request-timeout=10s", "-n", "ehos-env-#{c.environment}", "get", "pods"] ++
        ["-l", @workload, "-o", "json"]

    with {stdout, _stderr, 0} <- kubectl_stdout(args),
         {:ok, %{"items" => items}} <- Jason.decode(stdout) do
      {:ok, Enum.map(items, &workload_pod/1)}
    else
      {_stdout, stderr, status} -> {:unread, "kubectl exited #{status}: #{String.trim(stderr)}"}
      _not_a_list -> {:unread, "kubectl printed no list of pods"}
    end
  end

  defp workload_pod(%{"metadata" => metadata} = pod) do
    status = Map.get(pod, "status", %{})
    seed = Enum.find(Map.get(status, "initContainerStatuses", []), &(&1["name"] == "seed"))

    %{
      name: metadata["name"],
      phase: status["phase"],
      deleting: Map.has_key?(metadata, "deletionTimestamp"),
      seed: seed && Map.take(seed, ["state", "lastState", "restartCount"])
    }
  end

  # What a failed wait prints besides the pods. Each read is best effort: a failed one says
  # kubectl's error, not the test's end.
  defp ready(c) do
    read([
      ["-n", namespace(), "get", "ehosdeployment", c.deployment, "-o"],
      ~s|jsonpath={.status.conditions[?(@.type=="Ready")]}|
    ])
  end

  # The last 20 lines of each pod's seed container, cut of any credential: a crash says why.
  defp seed_logs(c, {:ok, pods}) do
    for %{name: name} <- pods, into: "" do
      logs =
        read([
          "-n",
          "ehos-env-#{c.environment}",
          "logs",
          name,
          "-c",
          "seed",
          "--tail=20",
          "--limit-bytes=16384"
        ])

      "#{name}'s seed logged:\n#{redacted(logs)}\n"
    end
  end

  defp seed_logs(_c, {:unread, _why}), do: ""

  # The header and the last 20 events.
  defp events(c),
    do:
      last_events(
        read(["-n", "ehos-env-#{c.environment}", "get", "events", "--sort-by=.lastTimestamp"])
      )

  defp last_events("unread" <> _why = unread), do: unread

  defp last_events(table) do
    case String.split(table, "\n", trim: true) do
      [header | rows] -> Enum.join([header | Enum.take(rows, -20)], "\n")
      [] -> "none"
    end
  end

  defp read(args) do
    case kubectl_stdout(["--request-timeout=10s" | List.flatten(args)]) do
      {stdout, _stderr, 0} -> stdout
      {_stdout, stderr, status} -> "unread (#{status}): #{String.trim(stderr)}"
    end
  end

  defp tables(c), do: psql!("SELECT count(*) FROM pg_tables WHERE schemaname = '#{c.schema}'")

  defp owner(c),
    do:
      psql!(
        "SELECT tableowner FROM pg_tables WHERE schemaname = '#{c.schema}' AND tablename = 'seeded'"
      )

  defp psql!(query) do
    kubectl_stdout!(
      ["-n", @data, "exec", "#{@instance}-1", "-c", "postgres", "--"] ++
        ["psql", "-d", "apps", "-tAc", query]
    )
    |> last_line()
  end

  test "an ephemeral environment's deployment is seeded after its migration, as the schema's owner, with its profile",
       %{ephemeral: c} do
    await("#{c.deployment} was not seeded", 300, fn -> seeded(c) == @profile end)

    assert owner(c) == "#{c.schema}_owner"

    # Its migration ran first: ledger's own tables are in the same schema, beside the seed's.
    assert String.to_integer(tables(c)) > 1
    await("#{c.deployment} was not applied", 120, fn -> condition(c, "Ready") == "Applied" end)

    # It runs at every start: a new pod seeds again, and succeeds on the rows it added before.
    await("#{c.deployment} has not one pod", 60, fn -> match?([_pod], pods(c)) end)
    [pod] = pods(c)
    kubectl!(["-n", "ehos-env-#{c.environment}", "delete", "pod", pod])

    await_seeded_again(c, pod, 180)

    assert seeded(c) == @profile
  end

  test "a production environment's deployment that asks to be seeded is refused, and nothing is made",
       %{production: c} do
    await("#{c.deployment} was not refused", 60, fn -> condition(c, "Ready") == "SeedRefused" end)

    assert schemas(c) == "0"

    assert {_output, status} =
             kubectl(["-n", "ehos-env-#{c.environment}", "get", "deployment", "ledger"])

    assert status != 0
  end
end
