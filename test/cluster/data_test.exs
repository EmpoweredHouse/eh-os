defmodule Ehos.Cluster.DataTest do
  # D-54: the chart's managed PostgreSQL instance in ehos-data, as the chart installs it: TLS, no
  # superuser, PUBLIC's rights on postgres and apps revoked, application roles admitted to apps
  # only, over TLS, and only EHOS's environment namespaces admitted on 5432.
  use Ehos.ClusterCase, async: true

  alias Ehos.Operator.Binding

  @moduletag :tmp_dir
  @moduletag evidence: "D-54"
  # An environment made and reconciled, then two probes, each waited for.
  @moduletag timeout: :timer.minutes(5)

  @data "ehos-data"
  @instance "shared"

  setup_all do
    # trial too: the test of the line between the two instances runs in it.
    for instance <- [@instance, "trial"] do
      await("#{instance} was not healthy", 120, fn ->
        phase =
          kubectl!(["-n", @data, "get", "cluster", instance, "-o", "jsonpath={.status.phase}"])
          |> last_line()

        phase == "Cluster in healthy state"
      end)
    end

    :ok
  end

  # As the instance's own superuser, over its local socket, which CloudNativePG keeps for itself.
  defp sql!(query) do
    kubectl_stdout!([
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

    # An environment the operator makes, with its deny-by-default, without which no pod runs there
    # (D-136), and the rule the operator would write for an application bound to the instance,
    # made here as the operator. "reached" needs both that rule out and ehos-data's rule in. The
    # other namespace has no rules of its own, and its pod carries the same labels, so only
    # ehos-data's rules, by namespace, refuse it.
    {environment, labels} = bound_environment!(dir)
    other = namespace!("cluster-test-data-other", %{}, dir)

    assert probe(environment, target, 5432, dir, labels, as: replicaset_controller()) =~ "reached"
    assert probe(other, target, 5432, dir, labels) =~ "blocked"
  end

  # #523, D-108: trial, where candidates' databases live, reaches no pod of shared, production's.
  # Its pod reaching its own address is the control, that the probe and the server work: it stays
  # inside the pod, where no network rule applies. Each instance here has one pod, so a rule's
  # replication between two is shown by the chart's tests alone.
  test "trial's pod reaches no pod of shared on 5432" do
    ip = fn pod ->
      kubectl!(["-n", @data, "get", "pod", pod, "-o", "jsonpath={.status.podIP}"]) |> last_line()
    end

    # pg_isready exits 0 when a server accepts connections, 2 when nothing answers in time.
    ready = fn target ->
      {_output, status} =
        kubectl([
          "-n",
          @data,
          "exec",
          "trial-1",
          "-c",
          "postgres",
          "--",
          "pg_isready",
          "-h",
          target,
          "-p",
          "5432",
          "-t",
          "5"
        ])

      status
    end

    assert ready.(ip.("trial-1")) == 0
    assert ready.(ip.("#{@instance}-1")) == 2
  end

  # D-54, D-55: ehos-data admits a namespace labelled as the operator's, so nobody else, a
  # cluster administrator included, may make one or label one so.
  test "only the operator marks a namespace as an environment's", %{tmp_dir: dir} do
    name = "cluster-test-data-#{System.unique_integer([:positive])}"
    managed = %{"app.kubernetes.io/managed-by" => "ehos-operator"}

    manifest = %{"apiVersion" => "v1", "kind" => "Namespace", "metadata" => %{"name" => name}}

    for labels <- [managed, %{"ehos.empowered.house/environment" => "production"}] do
      path = write!(put_in(manifest, ["metadata", "labels"], labels), dir)
      {output, status} = kubectl(["create", "--dry-run=server", "-f", path])

      assert status != 0
      assert output =~ "Only EHOS's operator"
    end

    # managed-by is a common label: Helm's own value, or any but the operator's, is someone else's.
    path =
      write!(
        put_in(manifest, ["metadata", "labels"], %{"app.kubernetes.io/managed-by" => "Helm"}),
        dir
      )

    assert {_output, 0} = kubectl(["create", "--dry-run=server", "-f", path])

    plain = namespace!("cluster-test-data-plain", %{}, dir)

    refused!(["label", "namespace", plain, "app.kubernetes.io/managed-by=ehos-operator"])

    # A label written through the status subresource is kept, so it is refused there too.
    refused!([
      "patch",
      "namespace",
      plain,
      "--subresource=status",
      "--type=merge",
      "-p",
      ~s({"metadata":{"labels":{"app.kubernetes.io/managed-by":"ehos-operator"}}})
    ])

    # Nor is an environment's namespace unmade, or its Pod Security relaxed.
    environment = environment_namespace!(dir)

    refused!(["label", "namespace", environment, "app.kubernetes.io/managed-by-"])
    refused!(["label", "namespace", environment, "ehos.empowered.house/environment-"])

    refused!([
      "label",
      "--overwrite",
      "namespace",
      environment,
      "pod-security.kubernetes.io/enforce=privileged"
    ])

    # Any other label is anyone's.
    assert {_output, 0} = kubectl(["label", "namespace", environment, "example.com/team=data"])
  end

  defp refused!(args) do
    {output, status} = kubectl(args)
    assert status != 0, "kubectl #{Enum.join(args, " ")} was allowed"
    assert output =~ "Only EHOS's operator"
  end

  defp bound_environment!(dir) do
    name = "cluster-test-data-#{System.unique_integer([:positive])}"

    binding = %Binding{
      application: "ledger",
      environment: name,
      resource: @instance,
      schema: "ledger"
    }

    namespace = Binding.namespace(binding)

    kubectl!(["-n", namespace(), "apply", "-f", write!(environment(name), dir)])

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])
    end)

    await("#{namespace}'s ehos-default-deny was not made", 60, fn ->
      match?(
        {_output, 0},
        kubectl(["-n", namespace, "get", "networkpolicy", "ehos-default-deny"])
      )
    end)

    rule = write!(Binding.network_policy(binding), dir)
    kubectl!(["--as", service_account("operator"), "create", "-f", rule])
    {namespace, %{Binding.application_label() => binding.application}}
  end

  defp environment_namespace!(dir) do
    environment = "cluster-test-data-#{System.unique_integer([:positive])}"
    name = "ehos-env-" <> environment

    manifest = %{
      "apiVersion" => "v1",
      "kind" => "Namespace",
      "metadata" => %{
        "name" => name,
        "labels" => %{
          "app.kubernetes.io/managed-by" => "ehos-operator",
          "ehos.empowered.house/environment" => environment,
          "pod-security.kubernetes.io/enforce" => "restricted",
          "pod-security.kubernetes.io/audit" => "restricted",
          "pod-security.kubernetes.io/warn" => "restricted"
        }
      }
    }

    kubectl!(["--as", service_account("operator"), "create", "-f", write!(manifest, dir)])
    on_exit(fn -> kubectl(["delete", "namespace", name, "--wait=false"]) end)
    name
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
