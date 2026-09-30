defmodule Ehos.Cluster.DataTest do
  # D-54: the chart's managed PostgreSQL instance in ehos-data, as the chart installs it: TLS, no
  # superuser, PUBLIC's rights on postgres and apps revoked, application roles admitted to apps
  # only, over TLS, and only EHOS's environment namespaces admitted on 5432.
  use Ehos.ClusterCase, async: true

  @moduletag :tmp_dir
  @moduletag evidence: "D-54"
  @moduletag timeout: :timer.minutes(3)

  @data "ehos-data"
  @instance "shared"

  setup_all do
    await("#{@instance} was not healthy", 120, fn ->
      phase =
        kubectl!(["-n", @data, "get", "cluster", @instance, "-o", "jsonpath={.status.phase}"])
        |> last_line()

      phase == "Cluster in healthy state"
    end)

    :ok
  end

  # As the instance's own superuser, over its local socket, which CloudNativePG keeps for itself.
  defp sql!(query) do
    kubectl!([
      "-n",
      @data,
      "exec",
      "#{@instance}-1",
      "-c",
      "postgres",
      "--",
      "psql",
      "-tAc",
      query
    ])
    |> last_line()
  end

  # A connection over TCP from inside the instance's pod, as `user` to `database`, with `sslmode`:
  # what PostgreSQL answers, refusal included.
  defp connect(user, database, sslmode) do
    {output, _status} =
      kubectl([
        "-n",
        @data,
        "exec",
        "#{@instance}-1",
        "-c",
        "postgres",
        "--",
        "env",
        "PGPASSWORD=not-the-password",
        "PGCONNECT_TIMEOUT=5",
        "psql",
        "host=127.0.0.1 user=#{user} dbname=#{database} sslmode=#{sslmode}",
        "-tAc",
        "SELECT 1"
      ])

    output
  end

  test "is healthy, serves TLS, and runs without a superuser's password" do
    assert sql!("SHOW ssl") == "on"

    {_output, status} = kubectl(["-n", @data, "get", "secret", "#{@instance}-superuser"])
    assert status != 0, "CloudNativePG made a superuser Secret"

    assert sql!("SELECT datdba::regrole FROM pg_database WHERE datname = 'apps'") == "apps_owner"
  end

  test "PUBLIC may not connect to postgres, nor create temporary tables in apps" do
    for {database, privilege} <- [{"postgres", "CONNECT"}, {"apps", "TEMPORARY"}] do
      assert sql!("SELECT has_database_privilege('public', '#{database}', '#{privilege}')") ==
               "f"
    end

    # Every application role needs CONNECT on apps, so PUBLIC keeps it there.
    assert sql!("SELECT has_database_privilege('public', 'apps', 'CONNECT')") == "t"
  end

  test "admits roles to apps only, over TLS, and apps_owner from nowhere" do
    # Reaching a password check is being admitted: the password is wrong on purpose.
    assert connect("someone", "apps", "require") =~ "password authentication failed"

    assert connect("someone", "apps", "disable") =~ "pg_hba.conf rejects connection"
    assert connect("someone", "postgres", "require") =~ "pg_hba.conf rejects connection"
    assert connect("apps_owner", "apps", "require") =~ "pg_hba.conf rejects connection"
  end

  test "admits EHOS's environment namespaces on 5432, and no other namespace", %{tmp_dir: dir} do
    target =
      kubectl!([
        "-n",
        @data,
        "get",
        "pod",
        "#{@instance}-1",
        "-o",
        "jsonpath={.status.podIP}"
      ])
      |> last_line()

    # Labelled as an environment's, with no network rules of its own, so only ehos-data's apply.
    environment =
      namespace!(
        "cluster-test-data-env",
        %{"app.kubernetes.io/managed-by" => "ehos-operator"},
        dir
      )

    other = namespace!("cluster-test-data-other", %{}, dir)

    assert probe(environment, target, 5432, dir) =~ "reached"
    assert probe(other, target, 5432, dir) =~ "blocked"
  end

  defp namespace!(prefix, labels, dir) do
    name = "#{prefix}-#{System.unique_integer([:positive])}"

    manifest = %{
      "apiVersion" => "v1",
      "kind" => "Namespace",
      "metadata" => %{"name" => name, "labels" => labels}
    }

    kubectl!(["create", "-f", write!(manifest, dir)])
    on_exit(fn -> kubectl(["delete", "namespace", name, "--wait=false"]) end)
    name
  end
end
