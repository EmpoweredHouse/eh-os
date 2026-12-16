defmodule Ehos.Cluster.ExternalResourceTest do
  # D-170: a PostgreSQL outside the installation, which a cloud's would be. Two servers stand for
  # it, PostgreSQL 16 and 15 in containers of their own on the cluster's Docker network, outside
  # ehos-data and outside CloudNativePG, at addresses in the last /28 of that network, which holds
  # no node. Pods find them by name through a CoreDNS rule of this test's. Each serves TLS with a
  # certificate of a CA of this test's own.
  #
  # The release is upgraded to list four databases there: one fit, one listed with another CA,
  # one whose managing role is the server's superuser, one on PostgreSQL 15. The operator checks
  # each, and its object says why it is fit or not. Then, as the operator's account, admission
  # admits in ehos-data only the check Job and the provisioning Job as EHOS's code makes them, and
  # in an environment's rule only a listed range on its port. A deployment bound to the fit one
  # gets its schema and roles there, and ehos-ledger migrates and serves from it. An ephemeral
  # environment's teardown drops them again, and a deployment told its data was ready gets no
  # empty schema. A third server, stopped for good, holds a teardown until its entry is marked
  # gone (D-192).
  #
  # D-240: every login of the check, the provisioning, the grants and ehos-ledger there is bound to
  # TLS. Two more entries sign in as a managing role whose password is stored as md5, for which the
  # server asks an md5 digest, so it offers no SCRAM-SHA-256-PLUS: at require the check refuses it
  # before it sends anything; at prefer it signs in, and warns.
  #
  # Sync, as every module that changes the release: ExUnit runs it after the async modules, and the
  # release is rolled back when it ends.
  use Ehos.ClusterCase, async: false

  import Ehos.ClusterAcme, only: [openssl!: 1]

  alias Ehos.ClusterRelease
  alias Ehos.Dev.ServerCheck
  alias Ehos.Operator.{Binding, ProvisionJob, ResourceCheckJob}

  @moduletag evidence: "D-170"
  @moduletag timeout: :timer.minutes(30)

  @network "k3d-ehos"
  @data "ehos-data"
  @writes "ehos-operator-writes"
  @environment_network "ehos-environment-network"
  @domain "stand-in.test"
  @coredns_key "ehos-stand-in.server"
  @coredns_rule "ehos.empowered.house/stand-in-rule"

  @servers [
    {"ehos-stand-in-16",
     "postgres:16.10-alpine@sha256:029660641a0cfc575b14f336ba448fb8a75fd595d42e1fa316b9fb4378742297",
     "pg16." <> @domain, 1},
    {"ehos-stand-in-15",
     "postgres:15.14-alpine@sha256:64583b3cb4f2010277bdd9749456de78e5c36f8956466ba14b0b96922e510950",
     "pg15." <> @domain, 2},
    # D-192: stopped for good by the test of a database that is gone.
    {"ehos-stand-in-gone",
     "postgres:16.10-alpine@sha256:029660641a0cfc575b14f336ba448fb8a75fd595d42e1fa316b9fb4378742297",
     "pggone." <> @domain, 3}
  ]

  # D-187: the chart lists a database once, so the entries the server of PostgreSQL 16 answers for,
  # each checked for one fault, reach it by names of their own.
  @aliases [
    "pg16-other-ca." <> @domain,
    "pg16-superuser." <> @domain,
    "pg16-md5." <> @domain,
    "pg16-md5-prefer." <> @domain
  ]

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-stand-in-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    File.chmod!(dir, 0o755)

    {range, addresses} = stand_in_addresses()
    passwords = %{manager: token(), superuser: token(), md5: token()}
    {ca, other_ca} = certificates!(dir)
    revision = ClusterRelease.revision()

    on_exit(fn -> restore(revision, dir) end)

    for {{name, image, _host, _index}, address} <- Enum.zip(@servers, addresses),
        do: server!(name, image, address, passwords, dir)

    names!(addresses)
    secrets!(passwords)

    entries = entries(range, ca, other_ca)
    values = Path.join(dir, "values.json")

    File.write!(
      values,
      Jason.encode!(%{
        "dataResources" => %{"external" => entries}
      })
    )

    ClusterRelease.upgrade!(["-f", values])

    %{
      range: range,
      address: hd(addresses),
      entries: Map.new(entries, &{&1["name"], &1}),
      dir: dir
    }
  end

  describe "the check" do
    test "finds the database outside fit, and grants its groups to the administrator's role" do
      status = await_checked("stand-in-fit")

      assert fit(status) == {"True", "Fit"}, inspect(status, pretty: true)

      assert Enum.map(status["checks"], & &1["name"]) == [
               "reachable",
               "certificate",
               "channelBinding",
               "signIn",
               "tlsRequired",
               "version",
               "superuser",
               "createDatabase",
               "createRole",
               "replication",
               "bypassRls",
               "grantConnect",
               "memberships",
               "publicDatabase",
               "publicConnect",
               "administratorRole",
               "overlap"
             ]

      assert "16." <> _minor = status["serverVersion"]

      # D-240: PostgreSQL 16 over TLS, with an ECDSA certificate, binds the managing role's login.
      assert channel_binding_line(status) ==
               %{
                 "name" => "channelBinding",
                 "passed" => true,
                 "message" => "The managing role's sign-in is bound to the TLS channel."
               },
             inspect(status, pretty: true)

      # #1720: what it signed in with, which the provisioning Job holds itself to.
      assert %{"caDigest" => <<_digest::binary-size(64)>>, "role" => role} =
               status["checkedWith"]

      assert role != ""

      # D-187: the check gives the administrator's role the groups of each schema in its database,
      # as the server's init makes one before any deployment, and lists one whose schema is in no
      # database of the entry, given to nobody. Groups of the module's other deployments may be
      # listed too, each the administrator's alone.
      dba = [%{"role" => "dba", "admin" => true, "inherit" => false, "set" => false}]

      assert {[schemaless], groups} =
               Enum.split_with(status["groups"], &(&1["name"] == "ehos_ledger_stand_in_read"))

      assert schemaless == %{
               "name" => "ehos_ledger_stand_in_read",
               "members" => 0,
               "listed" => []
             }

      assert %{"name" => "ehos_ledger_stand_in_kept_read", "members" => 1, "listed" => dba} in groups

      assert Enum.all?(
               groups,
               &(&1["name"] =~ ~r/^ehos_[a-z0-9_]+_(read|write)$/ and &1["members"] == 1 and
                   &1["listed"] == dba)
             ),
             inspect(groups, pretty: true)

      assert status["groupsOmitted"] == 0
    end

    test "says the certificate does not verify against another CA" do
      status = await_checked("stand-in-wrong-ca")

      assert fit(status) == {"False", "Unfit"}
      assert %{"certificate" => false, "reachable" => true} = lines(status)
    end

    test "says the managing role is a superuser" do
      status = await_checked("stand-in-superuser")

      assert fit(status) == {"False", "Unfit"}
      assert %{"superuser" => false} = lines(status)
    end

    test "says the server runs PostgreSQL 15" do
      status = await_checked("stand-in-old")

      assert fit(status) == {"False", "Unfit"}
      assert %{"version" => false} = lines(status)
      assert "15." <> _minor = status["serverVersion"]
    end

    # D-240: a login that binds only under prefer would sign this role in.
    @tag evidence: "D-240"
    test "refuses at require a managing role whose password is stored as md5, and names prefer" do
      status = await_checked("stand-in-md5")

      assert fit(status) == {"False", "Unfit"}, inspect(status, pretty: true)

      # Refused before any password: no line after channelBinding but the operator's overlap.
      assert Enum.map(status["checks"], & &1["name"]) ==
               ["reachable", "certificate", "channelBinding", "overlap"],
             inspect(status, pretty: true)

      assert %{"reachable" => true, "certificate" => true, "channelBinding" => false} =
               lines(status),
             inspect(status, pretty: true)

      assert channel_binding_line(status)["message"] =~
               "Store the managing role's password as SCRAM-SHA-256, or set the entry's " <>
                 "channelBinding to prefer.",
             inspect(status, pretty: true)
    end

    @tag evidence: "D-240"
    test "signs the md5 role in at the entry's prefer once require is refused, and warns" do
      status = await_checked("stand-in-md5-prefer")

      assert %{"channelBinding" => true, "signIn" => true} = lines(status),
             inspect(status, pretty: true)

      assert channel_binding_line(status)["message"] =~
               "the entry sets channelBinding to prefer. Whoever holds a certificate",
             inspect(status, pretty: true)
    end

    test "leaves no check Job behind once its result is written" do
      await_checked("stand-in-fit")

      await("the check Jobs of stand-in-fit were not deleted", 60, fn ->
        kubectl_stdout!([
          "-n",
          @data,
          "get",
          "jobs",
          "-l",
          "ehos.empowered.house/resource-check=stand-in-fit",
          "-o",
          "name"
        ]) == ""
      end)
    end
  end

  describe "admission in ehos-data" do
    setup %{entries: entries} do
      %{job: check_job(entries["stand-in-fit"])}
    end

    test "admits the check Job as EHOS's code makes it", %{job: job, dir: dir} do
      assert create_as(operator(), @data, job, dir) == :allowed
    end

    test "refuses another image, command, Secret, host, variable or label", %{job: job, dir: dir} do
      container = ["spec", "template", "spec", "containers", Access.at(0)]

      refused = [
        put_in(
          job,
          container ++ ["image"],
          "registry.example.com/other@sha256:" <> String.duplicate("b", 64)
        ),
        put_in(job, container ++ ["command"], ["/app/bin/ehos", "eval", "System.halt(0)"]),
        update_in(job, container ++ ["env"], &secret(&1, "stand-in-superuser-role")),
        update_in(job, container ++ ["env"], &host(&1, "elsewhere.example.com")),
        # D-240: the entry requires binding; a Job that lowers it is not the operator's.
        update_in(job, container ++ ["env"], &channel_binding(&1, "disable")),
        update_in(
          job,
          container ++ ["env"],
          &(&1 ++ [%{"name" => "PGOPTIONS", "value" => "-c role=x"}])
        ),
        update_in(job, container ++ ["args"], fn _ -> ["--more"] end),
        put_in(job, ["metadata", "labels", "cnpg.io/cluster"], "shared")
        |> put_in(["spec", "template", "metadata", "labels", "cnpg.io/cluster"], "shared")
      ]

      for manifest <- refused do
        assert create_as(operator(), @data, manifest, dir) == {:denied, @writes},
               inspect(manifest, pretty: true)
      end
    end

    test "refuses a second container, an init container and a service account's token", %{
      job: job,
      dir: dir
    } do
      pod = ["spec", "template", "spec"]
      [container] = get_in(job, pod ++ ["containers"])

      refused = [
        update_in(job, pod ++ ["containers"], &(&1 ++ [%{container | "name" => "second"}])),
        put_in(job, pod ++ ["initContainers"], [%{container | "name" => "first"}]),
        put_in(job, pod ++ ["automountServiceAccountToken"], true)
      ]

      for manifest <- refused do
        assert create_as(operator(), @data, manifest, dir) == {:denied, @writes}
      end
    end

    # A probe or a hook runs a command of its own in the pod that holds the managing role's
    # password; more pods, or more tries, open more of its connections.
    test "refuses a probe, a hook, another name for a host, more pods and more tries", %{
      job: job,
      dir: dir
    } do
      pod = ["spec", "template", "spec"]
      container = pod ++ ["containers", Access.at(0)]
      run = %{"exec" => %{"command" => ["/app/bin/ehos", "eval", "System.halt(0)"]}}

      refused = [
        put_in(job, container ++ ["startupProbe"], run),
        put_in(job, container ++ ["livenessProbe"], run),
        put_in(job, container ++ ["lifecycle"], %{"postStart" => run}),
        put_in(job, pod ++ ["hostAliases"], [
          %{"ip" => "10.0.0.1", "hostnames" => ["pg16.stand-in.test"]}
        ]),
        put_in(job, pod ++ ["dnsPolicy"], "None")
        |> put_in(pod ++ ["dnsConfig"], %{"nameservers" => ["10.0.0.1"]}),
        put_in(job, ["spec", "parallelism"], 50) |> put_in(["spec", "completions"], 50),
        put_in(job, ["spec", "backoffLimit"], 6),
        put_in(job, ["spec", "activeDeadlineSeconds"], 86_400)
      ]

      for manifest <- refused do
        assert create_as(operator(), @data, manifest, dir) == {:denied, @writes},
               inspect(manifest, pretty: true)
      end
    end

    test "refuses a check Job for a database the chart does not list, and a CronJob", %{
      job: job,
      dir: dir
    } do
      unlisted =
        job
        |> put_in(["metadata", "labels"], %{"ehos.empowered.house/resource-check" => "elsewhere"})
        |> put_in(["spec", "template", "metadata", "labels"], %{
          "ehos.empowered.house/resource-check" => "elsewhere"
        })

      assert create_as(operator(), @data, unlisted, dir) == {:denied, @writes}

      cron = %{
        "apiVersion" => "batch/v1",
        "kind" => "CronJob",
        "metadata" => %{"name" => "ehos-check-every-minute", "namespace" => @data},
        "spec" => %{"schedule" => "* * * * *", "jobTemplate" => %{"spec" => job["spec"]}}
      }

      refute create_as(operator(), @data, cron, dir) == :allowed
    end
  end

  # D-170: a binding on the database outside, as the governance plane writes its deployment. The
  # image is none that runs: the data comes before the workload, and is all this reads.
  describe "a deployment bound to the database outside" do
    setup %{dir: dir} do
      suffix = System.unique_integer([:positive])
      environment = "cluster-test-outside-#{suffix}"
      app = "out#{suffix}"
      schema = "ehos_#{app}_#{String.replace(environment, "-", "_")}"
      ns = "ehos-env-#{environment}"

      kubectl!(["-n", namespace(), "apply", "-f", write!(environment(environment), dir)])

      await("#{ns} was not made", 90, fn ->
        match?({_output, 0}, kubectl(["get", "namespace", ns]))
      end)

      deployment = %{
        "apiVersion" => "ehos.empowered.house/v1alpha1",
        "kind" => "EhosDeployment",
        "metadata" => %{
          "name" => "#{app}-#{environment}",
          "labels" => governance_labels(app, environment, schema)
        },
        "spec" => %{
          "application" => app,
          "environment" => environment,
          "image" => "ghcr.io/empoweredhouse/#{app}@sha256:" <> String.duplicate("a", 64),
          "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"},
          "data" => %{
            "resource" => "stand-in-fit",
            "schema" => schema,
            "location" => fit_location()
          }
        }
      }

      kubectl!([
        "--as",
        service_account("governance"),
        "-n",
        namespace(),
        "apply",
        "-f",
        write!(deployment, dir)
      ])

      on_exit(fn ->
        kubectl(["-n", namespace(), "delete", "ehosdeployment", "#{app}-#{environment}"])
        kubectl(["-n", namespace(), "delete", "ehosenvironment", environment, "--wait=false"])
      end)

      await("#{app} was not provisioned on stand-in-fit", 300, fn ->
        data_ready("#{app}-#{environment}") == "Provisioned"
      end)

      %{
        app: app,
        schema: schema,
        env_namespace: ns,
        deployment: deployment,
        owner: {"#{schema}_owner", password!(ns, schema, "owner")},
        runtime: {"#{schema}_app", password!(ns, schema, "app")}
      }
    end

    test "migrates as its owner role, serves as its runtime role, and cannot change its schema " <>
           "as the runtime role",
         %{schema: schema, owner: owner, runtime: runtime, address: address} do
      table = "#{schema}.entries"

      assert {_output, 0} =
               stand_in_sql(address, owner, "CREATE TABLE #{table} (id bigserial, amount int)")

      assert {_output, 0} =
               stand_in_sql(address, runtime, "INSERT INTO #{table} (amount) VALUES (7)")

      assert {output, 0} = stand_in_sql(address, runtime, "SELECT sum(amount) FROM #{table}")
      assert last_line(output) == "7"

      for {why, query} <- [
            {"CREATE TABLE", "CREATE TABLE #{schema}.more (id int)"},
            {"ALTER TABLE", "ALTER TABLE #{table} ADD COLUMN note text"},
            {"DROP TABLE", "DROP TABLE #{table}"}
          ] do
        assert {output, status} = stand_in_sql(address, runtime, query)
        assert status != 0, "#{why} as the runtime role was allowed: #{output}"
      end
    end

    # D-196: an upgrade that skips the check before it, as a chart rendered without the cluster
    # does, moves stand-in-fit to another name of the same server, whose certificate names it too.
    # The operator holds the deployment, its connection, its network rule and the check where the
    # governance plane resolved it. This deployment is written as the governance plane writes one,
    # with no binding in the register, so whether the register refuses the list is not asked here.
    test "holds the deployment where it was made when an upgrade without hooks moves its database",
         %{app: app, env_namespace: ns, schema: schema, entries: entries, dir: dir} do
      object = app <> "-" <> String.replace_prefix(ns, "ehos-env-", "")
      listed = values_file(%{"dataResources" => %{"external" => Map.values(entries)}}, dir)
      on_exit(fn -> ClusterRelease.upgrade!(["-f", listed]) end)
      connection = connection!(ns, schema)
      rule = network_rule!(ns, app)
      moved = Map.put(entries["stand-in-fit"], "host", Enum.at(@aliases, 1))

      others =
        entries
        |> Map.drop(["stand-in-fit", "stand-in-superuser"])
        |> Map.values()

      values = values_file(%{"dataResources" => %{"external" => [moved | others]}}, dir)
      assert ClusterRelease.upgrade(["--no-hooks", "-f", values], wait: :none) == :ok

      await("#{object} did not wait with ResourceMoved", 300, fn ->
        data_ready(object) == "ResourceMoved"
      end)

      await("stand-in-fit's check was not held", 300, fn ->
        fit(resource_status("stand-in-fit")) == {"False", "ResourceMoved"}
      end)

      # A digest: the connection holds the owner role's password, which a failure would print.
      assert connection!(ns, schema) == connection, "the copy's connection changed"
      assert network_rule!(ns, app) == rule
    end

    # D-170: a later deployment says its data was ready, which the definition admits; the binding
    # itself still does not move.
    test "admits a deployment that adds its data was ready, and none that moves its data", %{
      deployment: deployment,
      dir: dir
    } do
      ready = put_in(deployment, ["spec", "data", "ready"], true)
      assert {_output, 0} = dry_run_as_governance(ready, dir)

      moved = put_in(deployment, ["spec", "data", "resource"], "stand-in-wrong-ca")
      assert {output, status} = dry_run_as_governance(moved, dir)
      assert status != 0
      assert output =~ "spec.data does not move once given."

      # D-196: the place's host may lose or gain its trailing dot, but the place is not taken away,
      # nor its provider changed.
      dotted = update_in(deployment, ["spec", "data", "location", "host"], &(&1 <> "."))
      assert {_output, 0} = dry_run_as_governance(dotted, dir)

      for {why, changed} <- [
            {"taken away", update_in(deployment, ["spec", "data"], &Map.delete(&1, "location"))},
            {"another provider",
             put_in(deployment, ["spec", "data", "location"], %{"provider" => "cloudnativepg"})}
          ] do
        assert {output, status} = dry_run_as_governance(changed, dir)
        assert status != 0, "a place #{why} was admitted"
        assert output =~ "spec.data.location is not taken away, nor its provider changed.", why
      end
    end

    test "leaves the managing role no right to act as a role it made, and the groups to dba",
         %{schema: schema} do
      memberships =
        stand_in_superuser!("""
        SELECT g.rolname || ':' || m.rolname || ':' || a.admin_option || a.inherit_option ||
          a.set_option
        FROM pg_auth_members a JOIN pg_roles g ON g.oid = a.roleid
        JOIN pg_roles m ON m.oid = a.member
        WHERE g.rolname LIKE '#{schema}%' ORDER BY 1
        """)
        |> String.split("\n", trim: true)

      assert memberships == [
               "#{schema}_app:manager:truefalsefalse",
               "#{schema}_owner:manager:truefalsefalse",
               "#{schema}_read:dba:truefalsefalse",
               "#{schema}_read:manager:truefalsefalse",
               "#{schema}_write:dba:truefalsefalse",
               "#{schema}_write:manager:truefalsefalse"
             ]

      assert stand_in_superuser!(
               "SELECT pg_get_userbyid(nspowner) FROM pg_namespace WHERE nspname = '#{schema}'"
             ) == "#{schema}_owner"
    end

    test "reaches the listed range on its port from the application's pods alone, and no other " <>
           "address",
         %{app: app, env_namespace: ns, address: address, dir: dir} do
      labels = %{"ehos.empowered.house/application" => app}

      assert probe(ns, address, 5432, dir, labels, as: replicaset_controller()) =~ "reached"
      assert probe(ns, address, 5432, dir, %{}, until_blocked: true) =~ "blocked"

      # The node answers on the API server's port, outside the listed range.
      node = node_address!()

      assert probe(ns, node, 6443, dir, labels, as: replicaset_controller(), until_blocked: true) =~
               "blocked"
    end
  end

  # D-100, D-170: an ephemeral environment's teardown drops what its deployment got on the database
  # outside: the schema by the reclaim Job, as its owner; then the two roles and the two groups by
  # the provisioning Job, asked to remove; then the roles' passwords in ehos-data.
  describe "a teardown on the database outside" do
    setup %{dir: dir} do
      suffix = System.unique_integer([:positive])
      environment = "cluster-test-drop-#{suffix}"
      app = "drop#{suffix}"
      schema = "ehos_#{app}_#{String.replace(environment, "-", "_")}"
      object = "#{app}-#{environment}"

      kubectl!(["-n", namespace(), "apply", "-f", write!(environment(environment), dir)])

      on_exit(fn ->
        kubectl(["-n", namespace(), "delete", "ehosdeployment", object, "--wait=false"])
        kubectl(["-n", namespace(), "delete", "ehosenvironment", environment, "--wait=false"])
      end)

      await("ehos-env-#{environment} was not made", 90, fn ->
        match?({_output, 0}, kubectl(["get", "namespace", "ehos-env-#{environment}"]))
      end)

      deployment =
        outside_deployment(app, environment, %{
          "resource" => "stand-in-fit",
          "schema" => schema,
          "reclaim" => "delete"
        })

      apply_as_governance!(deployment, dir)

      await("#{app} was not provisioned on stand-in-fit", 300, fn ->
        data_ready(object) == "Provisioned"
      end)

      %{
        object: object,
        schema: schema,
        env_namespace: "ehos-env-#{environment}",
        passwords:
          for(role <- ["owner", "app"], do: data_password("stand-in-fit", app, environment, role))
      }
    end

    test "drops the schema with its data, then the roles and the groups, then their passwords",
         %{
           object: object,
           schema: schema,
           env_namespace: ns,
           address: address,
           passwords: passwords
         } do
      owner = {"#{schema}_owner", password!(ns, schema, "owner")}

      # D-198, D-202: each named after its resource, application and environment, which no
      # binding on another resource or of other names shares.
      for name <- passwords,
          do: assert({_output, 0} = kubectl(["-n", @data, "get", "secret", name]))

      assert {_output, 0} =
               stand_in_sql(address, owner, "CREATE TABLE #{schema}.entries (id bigserial)")

      assert stand_in_superuser!(
               "SELECT shobj_description(oid, 'pg_authid') FROM pg_roles " <>
                 "WHERE rolname = '#{schema}_app'"
             ) =~ "; dropped with its deployment"

      kubectl!(["-n", namespace(), "delete", "ehosdeployment", object, "--wait=false"])

      await("#{object} was not let go", 420, fn ->
        match?(
          {_output, status} when status != 0,
          kubectl(["-n", namespace(), "get", "ehosdeployment", object])
        )
      end)

      assert stand_in_superuser!("SELECT count(*) FROM pg_namespace WHERE nspname = '#{schema}'") ==
               "0"

      assert stand_in_superuser!(
               "SELECT count(*) FROM pg_roles WHERE rolname LIKE '#{schema}\\_%'"
             ) == "0"

      for name <- passwords do
        assert {_output, status} = kubectl(["-n", @data, "get", "secret", name])
        assert status != 0, "#{name} is still in #{@data}"
      end
    end
  end

  # D-170: a binding whose earlier deployment had its data ready, on a database where its schema
  # is not, is not given an empty one.
  describe "a deployment whose data was ready, on the database outside without its schema" do
    test "waits, says the data is gone, and makes nothing there", %{dir: dir} do
      suffix = System.unique_integer([:positive])
      environment = "cluster-test-gone-#{suffix}"
      app = "gone#{suffix}"
      schema = "ehos_#{app}_#{String.replace(environment, "-", "_")}"
      object = "#{app}-#{environment}"

      kubectl!(["-n", namespace(), "apply", "-f", write!(environment(environment), dir)])

      on_exit(fn ->
        kubectl(["-n", namespace(), "delete", "ehosdeployment", object, "--wait=false"])
        kubectl(["-n", namespace(), "delete", "ehosenvironment", environment, "--wait=false"])
      end)

      await("ehos-env-#{environment} was not made", 90, fn ->
        match?({_output, 0}, kubectl(["get", "namespace", "ehos-env-#{environment}"]))
      end)

      apply_as_governance!(
        outside_deployment(app, environment, %{
          "resource" => "stand-in-fit",
          "schema" => schema,
          "ready" => true
        }),
        dir
      )

      await("#{object} did not say its data is gone", 300, fn ->
        data_ready(object) == "DataGone"
      end)

      assert stand_in_superuser!(
               "SELECT count(*) FROM pg_roles WHERE rolname LIKE '#{schema}\\_%'"
             ) == "0"
    end
  end

  # D-187: an upgrade that would move a database a resource binding names is refused by the
  # chart's Job before Helm changes anything: the operator keeps its settings, and the
  # EhosResource its spec. One that no binding names may leave the list.
  describe "an upgrade that moves a bound database outside" do
    setup %{entries: entries, dir: dir} do
      environment = "cluster-test-bound-#{System.unique_integer([:positive])}"
      on_exit(fn -> outside_eval!(action: "remove", environment: environment) end)
      outside_eval!(action: "bind", environment: environment, resource: "stand-in-fit")

      %{
        fit: entries["stand-in-fit"],
        others:
          entries |> Map.delete("stand-in-fit") |> Map.values() |> Enum.sort_by(& &1["name"]),
        values: fn data -> values_file(%{"dataResources" => data}, dir) end
      }
    end

    test "is refused before the chart changes anything, for each way it moves", %{
      fit: fit,
      others: others,
      values: values
    } do
      # A Job that refused stays until the next upgrade; its pod carries the governance plane's
      # component label, by which other modules find the governance plane's pods.
      on_exit(fn ->
        kubectl!([
          "-n",
          namespace(),
          "delete",
          "job",
          "ehos-upgrade-check",
          "--ignore-not-found",
          "--cascade=foreground"
        ])
      end)

      settings = operator_settings()
      spec = resource_spec("stand-in-fit")
      shared = chart_default_instance()

      for {why, data} <- [
            {"taken away", %{"external" => others}},
            {"another host",
             %{"external" => [Map.put(fit, "host", "elsewhere.#{@domain}") | others]}},
            {"another port", %{"external" => [Map.put(fit, "port", 6432) | others]}},
            {"another database", %{"external" => [Map.put(fit, "database", "other") | others]}},
            {"moved to the instances' list",
             %{"postgres" => [shared, %{shared | "name" => "stand-in-fit"}], "external" => others}}
          ] do
        assert {:error, message} = ClusterRelease.upgrade(["-f", values.(data)]),
               "an upgrade with stand-in-fit #{why} was not refused"

        assert message =~ "pre-upgrade hooks failed", "#{why}: #{message}"
        assert upgrade_check_log() =~ "stand-in-fit, which resource bindings name", why
        assert operator_settings() == settings, "#{why} changed the operator's settings"
        assert resource_spec("stand-in-fit") == spec, "#{why} changed its EhosResource"
      end
    end

    test "lets a database no binding names leave the list", %{
      fit: fit,
      others: others,
      values: values
    } do
      kept = Enum.reject(others, &(&1["name"] == "stand-in-old"))

      # The module's other tests check stand-in-old: it is listed again after this one.
      on_exit(fn ->
        ClusterRelease.upgrade!(["-f", values.(%{"external" => [fit | others]})])
      end)

      assert ClusterRelease.upgrade(["-f", values.(%{"external" => [fit | kept]})]) == :ok
      refute "stand-in-old" in Enum.map(operator_settings()["externalResources"], & &1["name"])

      # The operator deletes its EhosResource an hour later, which its Role and admission admit.
      assert {_output, 0} = delete_as_operator("ehosresource", "stand-in-old")
    end
  end

  # D-170: ehos-ledger, deployed through the governance plane to an environment whose default
  # PostgreSQL is the database outside: its migration runs as the schema's owner, and it serves
  # as the runtime role.
  # D-192: an ephemeral environment on a database outside that is stopped for good is taken down
  # once the database's entry is marked gone: nothing is dropped there, the passwords go, the
  # governance plane records what was left, the name is free, and the entry then leaves the list.
  describe "a database outside that is gone for good" do
    @describetag evidence: "D-192"

    test "lets the teardown go once its entry is marked gone, and then leaves the list", %{
      entries: entries,
      dir: dir
    } do
      environment = "cluster-test-gone4good-#{System.unique_integer([:positive])}"
      object = "ledger-#{environment}"
      schema = "ehos_ledger_" <> String.replace(environment, "-", "_")
      listed = entries |> Map.values() |> Enum.sort_by(& &1["name"])

      values = fn external ->
        values_file(%{"dataResources" => %{"external" => external}}, dir)
      end

      gone =
        Enum.map(
          listed,
          &if(&1["name"] == "stand-in-gone", do: Map.put(&1, "gone", true), else: &1)
        )

      # D-100: the teardown of an environment of an application waits for its database. A run that
      # failed while the deployment's teardown waits for the stopped database marks it gone first,
      # so the teardown is let go and leaves no deployment held, then lists it again for the next.
      on_exit(fn ->
        outside_eval!(action: "remove", environment: environment)

        held? = fn ->
          match?({_output, 0}, kubectl(["-n", namespace(), "get", "ehosdeployment", object]))
        end

        # Up to 10 minutes, as the test waits after its own mark: listed again before the operator
        # saw the mark, the teardown would wait for the database again.
        if held?.() do
          ClusterRelease.upgrade(["-f", values.(gone)])

          Enum.reduce_while(1..120, nil, fn _try, nil ->
            if held?.(), do: {:cont, Process.sleep(5_000) && nil}, else: {:halt, :let_go}
          end)
        end

        ClusterRelease.upgrade(["-f", values.(listed)])
      end)

      await_fit("stand-in-gone")

      # D-100: only an ephemeral environment of an application has its data dropped, so only its
      # teardown waits for the database (#1825).
      outside_eval!(
        action: "deploy_owned",
        environment: environment,
        resource: "stand-in-gone",
        image: ServerCheck.ledger_image(),
        manifest: File.read!(ServerCheck.ledger_manifest())
      )

      await("#{object} was not provisioned on stand-in-gone", 420, fn ->
        data_ready(object) == "Provisioned"
      end)

      # D-202: the passwords in ehos-data, named after the resource, the application and the
      # environment.
      for role <- ["owner", "app"] do
        name = data_password("stand-in-gone", "ledger", environment, role)
        assert({_output, 0} = kubectl(["-n", @data, "get", "secret", name]), name)
      end

      # The database is stopped for good, and the environment removed: its teardown waits.
      {_output, 0} =
        System.cmd("docker", ["rm", "-f", "ehos-stand-in-gone"], stderr_to_stdout: true)

      outside_eval!(action: "remove", environment: environment)

      await("#{object}'s teardown did not wait for the database", 420, fn ->
        removed(object) == "DatabaseUnreachable"
      end)

      # The upgrade refuses no mark: only the removed environment is bound there.
      assert ClusterRelease.upgrade(["-f", values.(gone)]) == :ok

      await("#{object} was not let go", 600, fn ->
        match?(
          {_output, status} when status != 0,
          kubectl(["-n", namespace(), "get", "ehosdeployment", object])
        )
      end)

      assert {"False", "Gone"} =
               fit(
                 kubectl!([
                   "-n",
                   namespace(),
                   "get",
                   "ehosresource",
                   "stand-in-gone",
                   "-o",
                   "json"
                 ])
                 |> Jason.decode!()
                 |> Map.fetch!("status")
               )

      for role <- ["owner", "app"] do
        name = data_password("stand-in-gone", "ledger", environment, role)
        assert {_output, status} = kubectl(["-n", @data, "get", "secret", name])
        assert status != 0, "#{name} is still in #{@data}"
      end

      # The binding goes once no object names the schema, with what was left recorded.
      left =
        await("the binding on stand-in-gone was not deleted", 60, fn ->
          case outside_eval!(action: "left", resource: "stand-in-gone") do
            %{"bindings" => 0, "left" => left} -> left
            _bound -> false
          end
        end)

      assert %{"schema" => ^schema, "roles" => roles} =
               Enum.find(left, &(&1["schema"] == schema))

      assert roles == for(role <- ~w(owner app read write), do: "#{schema}_#{role}")

      # The name is free: an environment of the same name is made again.
      assert outside_eval!(action: "bind", environment: environment, resource: "stand-in-fit") ==
               %{"bound" => true}

      outside_eval!(action: "remove", environment: environment)

      kept = Enum.reject(listed, &(&1["name"] == "stand-in-gone"))
      assert ClusterRelease.upgrade(["-f", values.(kept)]) == :ok
      refute "stand-in-gone" in Enum.map(operator_settings()["externalResources"], & &1["name"])
    end
  end

  describe "ledger on the database outside" do
    @ledger_image ServerCheck.ledger_image()

    setup do
      require_pull_credential!(@ledger_image)
      environment = "outside-#{System.unique_integer([:positive])}"
      ns = "ehos-env-#{environment}"
      on_exit(fn -> outside_eval!(action: "remove", environment: environment) end)

      # D-170: the governance plane refuses a deployment until the check of the entry as it is
      # now passes, and an upgrade earlier in the run writes the object again.
      await_fit("stand-in-fit")

      outside_eval!(
        action: "deploy",
        environment: environment,
        resource: "stand-in-fit",
        image: @ledger_image,
        manifest: File.read!(ServerCheck.ledger_manifest())
      )

      await("the operator did not make ledger's workload in #{ns}", 420, fn ->
        match?({_output, 0}, kubectl(["-n", ns, "get", "deployment", "ledger"]))
      end)

      kubectl!(["-n", ns, "rollout", "status", "deployment/ledger", "--timeout=6m"])

      %{schema: "ehos_ledger_" <> String.replace(environment, "-", "_")}
    end

    test "migrates as its owner role and serves as its runtime role", %{schema: schema} do
      owners =
        stand_in_superuser!(
          "SELECT DISTINCT tableowner FROM pg_tables WHERE schemaname = '#{schema}'"
        )

      assert owners == "#{schema}_owner"

      await("ledger did not connect as #{schema}_app", 60, fn ->
        stand_in_superuser!(
          "SELECT count(*) > 0 FROM pg_stat_activity WHERE usename = '#{schema}_app'"
        ) == "t"
      end)
    end
  end

  # D-170: the provisioning Job, as admission holds it, beside the check Job.
  describe "admission of the provisioning Job" do
    setup %{entries: entries} do
      %{job: provision_job(entries["stand-in-fit"])}
    end

    test "admits it as EHOS's code makes it", %{job: job, dir: dir} do
      assert create_as(operator(), @data, job, dir) == :allowed
    end

    test "refuses another command, administrator, password Secret, limit, binding's names or check's",
         %{
           job: job,
           dir: dir
         } do
      container = ["spec", "template", "spec", "containers", Access.at(0)]

      set = fn job, name, value ->
        update_in(job, container ++ ["env"], fn env ->
          Enum.map(env, fn
            %{"name" => ^name} = variable -> value.(variable)
            variable -> variable
          end)
        end)
      end

      refused = [
        put_in(job, container ++ ["command"], [
          "/app/bin/ehos",
          "eval",
          "Ehos.Operator.ResourceCheck.run()"
        ]),
        set.(job, "EHOS_ADMINISTRATOR_ROLE", &%{&1 | "value" => "postgres"}),
        set.(job, "EHOS_OWNER_CONNECTION_LIMIT", &%{&1 | "value" => "500"}),
        set.(job, "EHOS_RUNTIME_PASSWORD", fn variable ->
          put_in(variable, ["valueFrom", "secretKeyRef", "name"], "stand-in-manager")
        end),
        # D-198: the name after the schema, which `a` in `b-c` and `a-b` in `c` share.
        set.(job, "EHOS_OWNER_PASSWORD", fn variable ->
          update_in(variable, ["valueFrom", "secretKeyRef", "name"], fn name ->
            name
            |> String.replace("ehos-role-stand-in-fit.", "ehos-role-ehos-")
            |> String.replace(".", "-")
          end)
        end),
        # D-202: the name without the resource, which the same names on another resource share,
        # and the name on another resource.
        set.(job, "EHOS_OWNER_PASSWORD", fn variable ->
          update_in(
            variable,
            ["valueFrom", "secretKeyRef", "name"],
            &String.replace(&1, "ehos-role-stand-in-fit.", "ehos-role-")
          )
        end),
        set.(job, "EHOS_RUNTIME_PASSWORD", fn variable ->
          update_in(
            variable,
            ["valueFrom", "secretKeyRef", "name"],
            &String.replace(&1, "ehos-role-stand-in-fit.", "ehos-role-stand-in-gone.")
          )
        end),
        # Another binding's names, whose passwords are not the ones it names.
        set.(job, "EHOS_APPLICATION", &%{&1 | "value" => "other"}),
        set.(job, "EHOS_ENVIRONMENT", &%{&1 | "value" => "Not A Label"}),
        # #1720: what the check signed in with, held to its pattern, and never left out.
        set.(job, "EHOS_CHECKED_CA_DIGEST", &%{&1 | "value" => "C0FFEE"}),
        update_in(
          job,
          container ++ ["env"],
          &Enum.reject(&1, fn variable -> variable["name"] == "EHOS_CHECKED_ROLE" end)
        ),
        update_in(job, container ++ ["env"], &(&1 ++ [%{"name" => "PGOPTIONS", "value" => "x"}])),
        put_in(job, container ++ ["startupProbe"], %{
          "exec" => %{"command" => ["/app/bin/ehos", "eval", "System.halt(0)"]}
        }),
        put_in(job, ["metadata", "labels", "ehos.empowered.house/resource-check"], "stand-in-fit")
      ]

      for manifest <- refused do
        assert create_as(operator(), @data, manifest, dir) == {:denied, @writes},
               inspect(manifest, pretty: true)
      end
    end
  end

  describe "admission of an environment's rule" do
    setup do
      name = "cluster-test-#{System.unique_integer([:positive])}"

      dir =
        Path.join(System.tmp_dir!(), "ehos-stand-in-env-#{System.unique_integer([:positive])}")

      kubectl!(["-n", namespace(), "apply", "-f", write!(environment(name), dir)])

      on_exit(fn ->
        kubectl(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])
        File.rm_rf!(dir)
      end)

      managed = "ehos-env-#{name}"

      await_operator_rights(managed)

      %{managed: managed, rule_dir: dir}
    end

    test "admits a listed range on its database's port, and nothing else", %{
      managed: managed,
      range: range,
      rule_dir: dir
    } do
      assert create_as(operator(), managed, rule(managed, range, 5432), dir) == :allowed

      for refused <- [
            rule(managed, "10.99.0.0/24", 5432),
            rule(managed, range, 5433),
            rule(managed, range, 5432, except: [String.replace(range, "/28", "/30")])
          ] do
        assert create_as(operator(), managed, refused, dir) == {:denied, @environment_network},
               inspect(refused, pretty: true)
      end
    end
  end

  test "the chart's admission policies hold the listed values and compile" do
    for policy <- [@writes, @environment_network] do
      status =
        kubectl_stdout!(["get", "validatingadmissionpolicy", policy, "-o", "json"])
        |> Jason.decode!()
        |> Map.fetch!("status")

      assert status["typeChecking"] in [%{}, nil], inspect(status, pretty: true)
    end
  end

  defp delete_as_operator(kind, name),
    do: kubectl(["--as", operator(), "-n", namespace(), "delete", kind, name, "--dry-run=server"])

  defp values_file(values, dir) do
    path = Path.join(dir, "values-#{System.unique_integer([:positive])}.json")
    File.write!(path, Jason.encode!(values))
    path
  end

  # The operator's settings, as the chart rendered them into its Deployment.
  defp operator_settings do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "deployment",
      "ehos-operator",
      "-o",
      ~s|jsonpath={.spec.template.spec.containers[0].env[?(@.name=="EHOS_ENVIRONMENT_SETTINGS")].value}|
    ])
    |> Jason.decode!()
  end

  defp resource_spec(name) do
    kubectl!(["-n", namespace(), "get", "ehosresource", name, "-o", "jsonpath={.spec}"])
    |> Jason.decode!()
  end

  defp upgrade_check_log,
    do: kubectl!(["-n", namespace(), "logs", "job/ehos-upgrade-check", "--tail=50"])

  # The chart's own first instance, as values.yaml lists it.
  defp chart_default_instance do
    "deploy/charts/ehos/values.yaml"
    |> YamlElixir.read_from_file!()
    |> get_in(["dataResources", "postgres"])
    |> hd()
  end

  defp outside_deployment(app, environment, data) do
    %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{
        "name" => "#{app}-#{environment}",
        "labels" => governance_labels(app, environment, data["schema"])
      },
      "spec" => %{
        "application" => app,
        "environment" => environment,
        "image" => "ghcr.io/empoweredhouse/#{app}@sha256:" <> String.duplicate("a", 64),
        "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"},
        "data" => Map.put_new(data, "location", fit_location())
      }
    }
  end

  # The labels the governance plane gives a deployment bound to stand-in-fit (Ehos.Deployments
  # .Cluster): the operator finds the deployments whose place holds a check by the resource's.
  defp governance_labels(app, environment, schema),
    do: %{
      "ehos.empowered.house/application" => app,
      "ehos.empowered.house/environment" => environment,
      "ehos.empowered.house/schema" => schema,
      "ehos.empowered.house/resource" => "stand-in-fit"
    }

  # D-196: where the register says stand-in-fit is, as the governance plane writes it into a
  # deployment bound there; the chart's default port.
  defp fit_location,
    do: %{
      "provider" => "external",
      "host" => "pg16." <> @domain,
      "port" => 5432,
      "database" => "ehos"
    }

  defp dry_run_as_governance(object, dir) do
    kubectl([
      "--as",
      service_account("governance"),
      "-n",
      namespace(),
      "apply",
      "--dry-run=server",
      "-f",
      write!(object, dir)
    ])
  end

  defp apply_as_governance!(object, dir) do
    kubectl!([
      "--as",
      service_account("governance"),
      "-n",
      namespace(),
      "apply",
      "-f",
      write!(object, dir)
    ])
  end

  defp outside_eval!(bindings),
    do: governance_eval!("test/support/cluster/outside_deployment.exs", "OUTSIDE", bindings)

  # The reason a deleted deployment's removal waits with.
  defp removed(deployment) do
    case kubectl([
           "-n",
           namespace(),
           "get",
           "ehosdeployment",
           deployment,
           "-o",
           ~s|jsonpath={.status.conditions[?(@.type=="Removed")].reason}|
         ]) do
      {output, 0} -> last_line(output)
      _gone -> nil
    end
  end

  defp data_ready(deployment) do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "ehosdeployment",
      deployment,
      "-o",
      ~s|jsonpath={.status.conditions[?(@.type=="DataReady")].reason}|
    ])
    |> last_line()
  end

  # A role's password in ehos-data on a database outside the installation (D-198, D-202).
  defp data_password(resource, application, environment, role),
    do: "ehos-role-#{resource}.#{application}.#{environment}-#{role}"

  # The copy in the environment's namespace, which the workload is given.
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

  # Runs `query` as `{role, password}` on the PostgreSQL 16 stand-in, over TCP and TLS to its own
  # address. The password and the query reach the container on stdin, one line each.
  defp stand_in_sql(address, {role, password}, query) do
    [{name, _image, _host, _index} | _older] = @servers

    remote =
      "read -r PGPASSWORD; read -r QUERY; export PGPASSWORD; PGCONNECT_TIMEOUT=5 exec psql " <>
        ~s|"host=#{address} user=#{role} dbname=ehos sslmode=require" | <>
        ~s|-v ON_ERROR_STOP=1 -tAc "$QUERY"|

    System.cmd(
      "sh",
      [
        "-c",
        ~s|printf '%s\\n%s\\n' "$PASSWORD" "$QUERY" \| docker exec -i #{name} sh -c '#{remote}'|
      ],
      env: [{"PASSWORD", password}, {"QUERY", query}],
      stderr_to_stdout: true
    )
  end

  # As the stand-in's superuser, on its local socket.
  defp stand_in_superuser!(query) do
    [{name, _image, _host, _index} | _older] = @servers

    {output, 0} =
      System.cmd("docker", ["exec", name, "psql", "-U", "postgres", "-d", "ehos", "-tAc", query],
        stderr_to_stdout: true
      )

    String.trim(output)
  end

  defp node_address! do
    kubectl!([
      "get",
      "nodes",
      "-o",
      ~s|jsonpath={.items[0].status.addresses[?(@.type=="InternalIP")].address}|
    ])
    |> last_line()
  end

  # The object's status once the operator has written a check's result.
  defp await_checked(name) do
    await("#{name} was not checked", 300, fn -> checked(name) end)
  end

  # Fit for the object's current generation, as the governance plane needs before it decides.
  defp await_fit(name) do
    await("#{name} was not found fit", 300, fn ->
      with {json, 0} <- kubectl(["-n", namespace(), "get", "ehosresource", name, "-o", "json"]),
           %{"metadata" => %{"generation" => generation}, "status" => %{} = status} <-
             Jason.decode!(json) do
        status["observedGeneration"] == generation and
          Enum.any?(
            List.wrap(status["conditions"]),
            &match?(
              %{"type" => "Fit", "status" => "True", "observedGeneration" => ^generation},
              &1
            )
          )
      else
        _not_yet -> false
      end
    end)
  end

  defp checked(name) do
    with {json, 0} <- kubectl(["-n", namespace(), "get", "ehosresource", name, "-o", "json"]),
         %{"checks" => checks} = status when is_list(checks) <- Jason.decode!(json)["status"] do
      status
    else
      _not_yet -> nil
    end
  end

  defp fit(status) do
    condition = Enum.find(status["conditions"] || [], &(&1["type"] == "Fit")) || %{}
    {condition["status"], condition["reason"]}
  end

  defp resource_status(name) do
    {json, 0} = kubectl(["-n", namespace(), "get", "ehosresource", name, "-o", "json"])
    Jason.decode!(json)["status"] || %{}
  end

  # A digest of the owner role's connection in the copy in the environment's namespace, its
  # DATABASE_URL, which holds its password.
  defp connection!(ns, schema) do
    kubectl!([
      "-n",
      ns,
      "get",
      "secret",
      "ehos-role-" <> String.replace("#{schema}_owner", "_", "-"),
      "-o",
      "jsonpath={.data.uri}"
    ])
    |> last_line()
    |> then(&:crypto.hash(:sha256, &1))
  end

  # The rule that lets the application's pods reach the database, as the operator wrote it.
  defp network_rule!(ns, app) do
    kubectl!(["-n", ns, "get", "networkpolicy", "ehos-data-" <> app, "-o", "jsonpath={.spec}"])
    |> last_line()
  end

  defp lines(status), do: Map.new(status["checks"], &{&1["name"], &1["passed"]})

  defp operator, do: service_account("operator")

  # The check Job of `entry`, as the operator makes it with the image the cluster runs.
  defp check_job(entry) do
    image =
      kubectl_stdout!([
        "-n",
        namespace(),
        "get",
        "deployment",
        "ehos-operator",
        "-o",
        "jsonpath={.spec.template.spec.containers[0].image}"
      ])

    settings = %{Ehos.OperatorSettings.environment() | image: image, pull_credential: nil}

    listed = %{
      version: entry["version"],
      host: entry["host"],
      port: 5432,
      database: entry["database"],
      address_ranges: entry["addressRanges"],
      managing_role_secret: entry["managingRoleSecret"],
      administrator_role: entry["administratorRole"],
      gone: false,
      channel_binding: :require
    }

    now = DateTime.utc_now() |> DateTime.truncate(:second)
    ResourceCheckJob.job(entry["name"], "uid", listed, 1, now, settings)
  end

  # The provisioning Job of a binding on `entry`, as the operator makes it with the image the
  # cluster runs.
  defp provision_job(entry) do
    image =
      kubectl_stdout!([
        "-n",
        namespace(),
        "get",
        "deployment",
        "ehos-operator",
        "-o",
        "jsonpath={.spec.template.spec.containers[0].image}"
      ])

    settings = %{Ehos.OperatorSettings.environment() | image: image, pull_credential: nil}

    listed = %{
      version: entry["version"],
      host: entry["host"],
      port: 5432,
      database: entry["database"],
      address_ranges: entry["addressRanges"],
      managing_role_secret: entry["managingRoleSecret"],
      administrator_role: entry["administratorRole"],
      gone: false,
      channel_binding: :require
    }

    binding = %Binding{
      application: "ledger",
      environment: "admission",
      resource: entry["name"],
      schema: "ehos_ledger_admission"
    }

    ProvisionJob.job(binding, listed, settings, %{owner: "a", app: "b"}, %{
      ca_digest: String.duplicate("c", 64),
      role: "stand_in_managing"
    })
  end

  defp secret(env, name) do
    Enum.map(env, fn
      %{"name" => "PGPASSWORD"} = variable ->
        put_in(variable, ["valueFrom", "secretKeyRef", "name"], name)

      variable ->
        variable
    end)
  end

  defp channel_binding(env, value) do
    Enum.map(env, fn
      %{"name" => "PGCHANNELBINDING"} -> %{"name" => "PGCHANNELBINDING", "value" => value}
      variable -> variable
    end)
  end

  defp channel_binding_line(status),
    do: Enum.find(status["checks"] || [], &(&1["name"] == "channelBinding"))

  defp host(env, host) do
    Enum.map(env, fn
      %{"name" => "PGHOST"} -> %{"name" => "PGHOST", "value" => host}
      variable -> variable
    end)
  end

  defp rule(namespace, range, port, opts \\ []) do
    block = %{"cidr" => range}
    block = if opts[:except], do: Map.put(block, "except", opts[:except]), else: block

    %{
      "apiVersion" => "networking.k8s.io/v1",
      "kind" => "NetworkPolicy",
      "metadata" => %{
        "name" => "ehos-data-stand-in",
        "namespace" => namespace,
        "labels" => %{"app.kubernetes.io/managed-by" => "ehos-operator"}
      },
      "spec" => %{
        "podSelector" => %{"matchLabels" => %{"ehos.empowered.house/application" => "ledger"}},
        "policyTypes" => ["Egress"],
        "egress" => [
          %{"to" => [%{"ipBlock" => block}], "ports" => [%{"port" => port, "protocol" => "TCP"}]}
        ]
      }
    }
  end

  # The four databases the release lists, all at the stand-ins' /28.
  defp entries(range, ca, other_ca) do
    fit = %{
      "name" => "stand-in-fit",
      "version" => 16,
      "host" => "pg16." <> @domain,
      "database" => "ehos",
      "ca" => ca,
      "addressRanges" => [range],
      "managingRoleSecret" => "stand-in-manager",
      "administratorRole" => "dba"
    }

    [
      fit,
      %{fit | "name" => "stand-in-wrong-ca", "host" => Enum.at(@aliases, 0), "ca" => other_ca},
      %{
        fit
        | "name" => "stand-in-superuser",
          "host" => Enum.at(@aliases, 1),
          "managingRoleSecret" => "stand-in-superuser-role"
      },
      %{fit | "name" => "stand-in-old", "host" => "pg15." <> @domain},
      %{fit | "name" => "stand-in-gone", "host" => "pggone." <> @domain},
      # D-240: a managing role the server asks an md5 digest of. No administratorRole: the role
      # made no group, and a check of it grants or takes back none.
      md5_entry(fit, "stand-in-md5", Enum.at(@aliases, 2), "require"),
      md5_entry(fit, "stand-in-md5-prefer", Enum.at(@aliases, 3), "prefer")
    ]
  end

  defp md5_entry(fit, name, host, channel_binding) do
    fit
    |> Map.delete("administratorRole")
    |> Map.merge(%{
      "name" => name,
      "host" => host,
      "managingRoleSecret" => "stand-in-md5-role",
      "channelBinding" => channel_binding
    })
  end

  # The last /28 of the cluster's Docker network, and its first three addresses: the nodes take
  # the first addresses of the network, so none is there.
  defp stand_in_addresses do
    {json, 0} = System.cmd("docker", ["network", "inspect", @network])

    subnet =
      json
      |> Jason.decode!()
      |> hd()
      |> get_in(["IPAM", "Config"])
      |> Enum.map(& &1["Subnet"])
      |> Enum.find(&(not String.contains?(&1, ":")))

    [address, prefix] = String.split(subnet, "/")
    {:ok, {a, b, c, d}} = :inet.parse_ipv4strict_address(String.to_charlist(address))
    base = Bitwise.bsl(a, 24) + Bitwise.bsl(b, 16) + Bitwise.bsl(c, 8) + d
    size = Bitwise.bsl(1, 32 - String.to_integer(prefix))
    last = base + size - 16

    {ip(last) <> "/28", [ip(last + 1), ip(last + 2), ip(last + 3)]}
  end

  defp ip(n) do
    Enum.map_join([24, 16, 8, 0], ".", &(n |> Bitwise.bsr(&1) |> Bitwise.band(255)))
  end

  defp token, do: 24 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  # A CA of the test's own, a server certificate from it for every name the stand-ins answer to,
  # and a second CA that signed nothing the servers present.
  defp certificates!(dir) do
    path = &Path.join(dir, &1)

    for name <- ["ca", "other-ca"] do
      openssl!(~w(ecparam -name prime256v1 -genkey -noout -out #{path.("#{name}.key")}))

      openssl!(
        ~w(req -x509 -new -key #{path.("#{name}.key")} -subj /CN=#{name} -days 2 -out #{path.("#{name}.crt")})
      )
    end

    openssl!(~w(ecparam -name prime256v1 -genkey -noout -out #{path.("server.key")}))

    openssl!(
      ~w(req -new -key #{path.("server.key")} -subj /CN=pg16.#{@domain} -out #{path.("server.csr")})
    )

    # Every server's name and the other names of the first, so a server added to @servers is
    # named too.
    hosts = for {_name, _image, host, _index} <- @servers, do: host
    names = Enum.map_join(hosts ++ @aliases, ",", &"DNS:#{&1}")
    File.write!(path.("san.ext"), "subjectAltName=#{names}\n")

    openssl!(
      ~w(x509 -req -in #{path.("server.csr")} -CA #{path.("ca.crt")} -CAkey #{path.("ca.key")}
         -CAcreateserial -days 2 -extfile #{path.("san.ext")} -out #{path.("server.crt")})
    )

    for file <- ["server.key", "server.crt"], do: File.chmod!(path.(file), 0o644)
    {File.read!(path.("ca.crt")), File.read!(path.("other-ca.crt"))}
  end

  # A server that takes connections over TLS alone, prepared as D-170 tells an administrator: the
  # managing role may create roles, has CREATE on its one database and may grant CONNECT there
  # (D-189), PUBLIC has no TEMPORARY, CREATE or CONNECT there and no CONNECT elsewhere. D-240: a
  # second managing role, prepared the same way, has its password stored as md5, and pg_hba asks
  # it for an md5 digest, as a server with an old role does. Its own
  # groups stand for ones a provisioning made: one whose schema is in its database, which the
  # check gives the administrator's role, and one with no schema there, which the check gives
  # nobody (D-187).
  defp server!(name, image, address, passwords, dir) do
    File.write!(Path.join(dir, "pg_hba.conf"), """
    local all all trust
    hostssl all manager_md5 0.0.0.0/0 md5
    hostssl all all 0.0.0.0/0 scram-sha-256
    host all all 0.0.0.0/0 reject
    """)

    File.mkdir_p!(Path.join(dir, "init"))

    File.write!(Path.join([dir, "init", "init.sql"]), """
    CREATE ROLE manager LOGIN PASSWORD '#{passwords.manager}' CREATEROLE CONNECTION LIMIT 10;
    CREATE ROLE dba LOGIN PASSWORD '#{token()}';
    CREATE DATABASE ehos;
    GRANT CREATE ON DATABASE ehos TO manager;
    GRANT CONNECT ON DATABASE ehos TO manager WITH GRANT OPTION;
    SET password_encryption = 'md5';
    CREATE ROLE manager_md5 LOGIN PASSWORD '#{passwords.md5}' CREATEROLE CONNECTION LIMIT 10;
    RESET password_encryption;
    GRANT CREATE ON DATABASE ehos TO manager_md5;
    GRANT CONNECT ON DATABASE ehos TO manager_md5 WITH GRANT OPTION;
    GRANT CONNECT ON DATABASE ehos TO dba;
    REVOKE CONNECT, TEMPORARY, CREATE ON DATABASE ehos FROM PUBLIC;
    REVOKE CONNECT ON DATABASE postgres FROM PUBLIC;
    REVOKE CONNECT ON DATABASE template1 FROM PUBLIC;
    SET ROLE manager;
    CREATE ROLE ehos_ledger_stand_in_read NOLOGIN;
    \\connect ehos
    SET ROLE manager;
    CREATE ROLE ehos_ledger_stand_in_kept_owner NOLOGIN;
    CREATE ROLE ehos_ledger_stand_in_kept_read NOLOGIN;
    RESET ROLE;
    CREATE SCHEMA ehos_ledger_stand_in_kept AUTHORIZATION ehos_ledger_stand_in_kept_owner;
    """)

    for file <- ["pg_hba.conf", "init/init.sql"], do: File.chmod!(Path.join(dir, file), 0o644)
    File.chmod!(Path.join(dir, "init"), 0o755)

    _ = System.cmd("docker", ["rm", "-f", name], stderr_to_stdout: true)

    start = """
    cp /stand-in/server.key /stand-in/server.crt /var/lib/postgresql/ &&
    chown postgres:postgres /var/lib/postgresql/server.key /var/lib/postgresql/server.crt &&
    chmod 600 /var/lib/postgresql/server.key &&
    exec docker-entrypoint.sh postgres -c ssl=on
      -c ssl_cert_file=/var/lib/postgresql/server.crt
      -c ssl_key_file=/var/lib/postgresql/server.key
      -c hba_file=/stand-in/pg_hba.conf
    """

    {output, status} =
      System.cmd(
        "docker",
        [
          "run",
          "-d",
          "--name",
          name,
          "--network",
          @network,
          "--ip",
          address,
          "-e",
          "POSTGRES_PASSWORD=" <> passwords.superuser,
          "-v",
          "#{dir}:/stand-in:ro",
          "-v",
          "#{Path.join(dir, "init")}:/docker-entrypoint-initdb.d:ro",
          image,
          "sh",
          "-c",
          String.replace(start, "\n", " ")
        ],
        stderr_to_stdout: true
      )

    assert status == 0, "docker run #{name} exited #{status}:\n#{output}"

    await("#{name} did not take connections", 120, fn ->
      match?(
        {_output, 0},
        System.cmd("docker", ["exec", name, "pg_isready", "-h", address, "-U", "postgres"],
          stderr_to_stdout: true
        )
      )
    end)
  end

  # CoreDNS answers the stand-ins' names inside the cluster, as k3s imports *.server files.
  defp names!(addresses) do
    hosts =
      for {{_name, _image, host, _index}, address} <- Enum.zip(@servers, addresses),
          do: "    #{address} #{host}"

    # The other names of the server of PostgreSQL 16, the first of the servers.
    hosts = hosts ++ for alias <- @aliases, do: "    #{hd(addresses)} #{alias}"

    block = "#{@domain}:53 {\n  hosts {\n#{Enum.join(hosts, "\n")}\n  }\n}\n"
    patch = Jason.encode!(%{"data" => %{@coredns_key => block}})

    kubectl!([
      "-n",
      "kube-system",
      "patch",
      "configmap",
      "coredns-custom",
      "--type=merge",
      "-p",
      patch
    ])

    restart_coredns!()
  end

  defp restart_coredns! do
    patch =
      Jason.encode!(%{
        "spec" => %{
          "template" => %{
            "metadata" => %{"annotations" => %{@coredns_rule => token()}}
          }
        }
      })

    kubectl!(["-n", "kube-system", "patch", "deployment", "coredns", "--type=merge", "-p", patch])
    kubectl!(["-n", "kube-system", "rollout", "status", "deployment/coredns", "--timeout=2m"])
  end

  # The administrator's Secrets: the managing role, and the server's superuser in its place.
  defp secrets!(passwords) do
    for {name, user, password} <- [
          {"stand-in-manager", "manager", passwords.manager},
          {"stand-in-superuser-role", "postgres", passwords.superuser},
          {"stand-in-md5-role", "manager_md5", passwords.md5}
        ] do
      kubectl(["-n", @data, "delete", "secret", name, "--ignore-not-found"])

      # On stdin, not in kubectl's arguments, which a failure prints; created, not applied, which
      # would copy the password into an annotation.
      secret = %{
        "apiVersion" => "v1",
        "kind" => "Secret",
        "metadata" => %{"name" => name, "namespace" => @data},
        "type" => "kubernetes.io/basic-auth",
        "stringData" => %{"username" => user, "password" => password}
      }

      {_stdout, stderr, status} =
        kubectl_stdout(["-n", @data, "create", "-f", "-"], Jason.encode!(secret))

      if status != 0,
        do: flunk("the Secret #{name} was not created (#{status}): #{redacted(stderr)}")
    end
  end

  # The release back as it was, then what the release does not own: the objects its hook wrote,
  # the check Jobs, the Secrets, the names and the servers.
  defp restore(revision, dir) do
    {output, status} = ClusterRelease.rollback(revision)
    if status != 0, do: IO.puts("helm rollback to #{revision} exited #{status}:\n#{output}")

    for name <- [
          "stand-in-fit",
          "stand-in-wrong-ca",
          "stand-in-superuser",
          "stand-in-old",
          "stand-in-gone",
          "stand-in-md5",
          "stand-in-md5-prefer"
        ] do
      kubectl(["-n", namespace(), "delete", "ehosresource", name, "--ignore-not-found"])
    end

    kubectl(["-n", @data, "delete", "jobs", "-l", "ehos.empowered.house/resource-check"])

    kubectl([
      "-n",
      @data,
      "delete",
      "secret",
      "stand-in-manager",
      "stand-in-superuser-role",
      "stand-in-md5-role",
      "--ignore-not-found"
    ])

    patch = Jason.encode!(%{"data" => %{@coredns_key => nil}})

    kubectl([
      "-n",
      "kube-system",
      "patch",
      "configmap",
      "coredns-custom",
      "--type=merge",
      "-p",
      patch
    ])

    restart_coredns!()

    for {name, _image, _host, _index} <- @servers,
        do: System.cmd("docker", ["rm", "-f", name], stderr_to_stdout: true)

    File.rm_rf!(dir)
  end
end
