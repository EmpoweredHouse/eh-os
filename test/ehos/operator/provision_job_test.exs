defmodule Ehos.Operator.ProvisionJobTest do
  # D-170: the provisioning Job of a binding on a database outside the installation, as admission
  # admits it in ehos-data.
  use ExUnit.Case, async: true

  alias Ehos.Operator.{Binding, Environment, ProvisionJob}

  @moduletag evidence: "D-170"

  doctest ProvisionJob

  @entry %{
    version: 17,
    host: "billing-db.example.com",
    port: 6432,
    database: "user",
    address_ranges: ["10.20.0.0/24"],
    managing_role_secret: "billing-db-managing-role",
    administrator_role: "dba@example.com",
    gone: false,
    channel_binding: :require
  }

  # D-224: what adds a directory before the release's lib/ in the code server's path, names where
  # the boot reads `.erlang`, or loads a native library. The chart's `image_code_path_test.yaml`
  # lists every other place that holds the same names: change them together.
  @code_path_variables ~r/\A(ERL_.*|ELIXIR_ERL_OPTIONS|RELEASE_.*|LD_.*|HOME|XDG_CONFIG_HOME)\z/

  @binding %Binding{
    application: "ledger",
    environment: "production",
    resource: "billing-db",
    schema: "ehos_ledger_production"
  }

  @copies %{owner: "uid-owner", app: "uid-app"}
  @checked %{ca_digest: String.duplicate("c", 64), role: "ehos_managing"}

  defp settings(changes \\ %{}), do: Map.merge(Ehos.OperatorSettings.environment(), changes)

  defp secret(name, secret, key),
    do: %{"name" => name, "valueFrom" => %{"secretKeyRef" => %{"name" => secret, "key" => key}}}

  test "runs EHOS's image in ehos-data as the managing role, with the binding's passwords" do
    job = ProvisionJob.job(@binding, @entry, settings(), @copies, @checked)
    %{"spec" => %{"template" => %{"metadata" => template, "spec" => pod}} = spec} = job
    [container] = pod["containers"]

    assert job["metadata"]["namespace"] == "ehos-data"

    assert job["metadata"]["labels"] == %{
             "ehos.empowered.house/resource-provision" => "billing-db"
           }

    assert template["labels"] == job["metadata"]["labels"]
    assert %{"backoffLimit" => 0, "activeDeadlineSeconds" => 300} = spec
    assert pod["automountServiceAccountToken"] == false
    assert container["image"] == settings().image
    assert container["command"] == ["/app/bin/ehos", "eval", "Ehos.Operator.Provision.run()"]

    assert container["env"] == [
             %{"name" => "EHOS_ROLE", "value" => "operator"},
             %{"name" => "PGHOST", "value" => "billing-db.example.com"},
             %{"name" => "PGPORT", "value" => "6432"},
             %{"name" => "PGDATABASE", "value" => "user"},
             secret("PGUSER", "billing-db-managing-role", "username"),
             secret("PGPASSWORD", "billing-db-managing-role", "password"),
             %{"name" => "PGSSLROOTCERT", "value" => "/etc/ehos/resource-ca/ca.crt"},
             %{"name" => "PGCHANNELBINDING", "value" => "require"},
             %{"name" => "EHOS_ADMINISTRATOR_ROLE", "value" => "dba@example.com"},
             %{
               "name" => "EHOS_OWNER_CONNECTION_LIMIT",
               "value" => to_string(settings().owner_connection_limit)
             },
             %{
               "name" => "EHOS_RUNTIME_CONNECTION_LIMIT",
               "value" => to_string(settings().runtime_connection_limit)
             },
             %{"name" => "EHOS_APPLICATION", "value" => "ledger"},
             %{"name" => "EHOS_ENVIRONMENT", "value" => "production"},
             # D-202: named after the resource, the application and the environment apart.
             secret(
               "EHOS_OWNER_PASSWORD",
               "ehos-role-billing-db.ledger.production-owner",
               "password"
             ),
             secret(
               "EHOS_RUNTIME_PASSWORD",
               "ehos-role-billing-db.ledger.production-app",
               "password"
             ),
             %{"name" => "EHOS_CHECKED_CA_DIGEST", "value" => String.duplicate("c", 64)},
             %{"name" => "EHOS_CHECKED_ROLE", "value" => "ehos_managing"}
           ]

    assert pod["volumes"] == [
             %{"name" => "resource-ca", "configMap" => %{"name" => "ehos-data-ca-billing-db"}},
             Environment.tmp_volume(settings())
           ]
  end

  # D-240: the entry's value, which admission holds to the chart's.
  test "gives the Job the entry's channel binding" do
    for binding <- [:prefer, :disable] do
      job =
        ProvisionJob.job(
          @binding,
          %{@entry | channel_binding: binding},
          settings(),
          @copies,
          @checked
        )

      [container] = job["spec"]["template"]["spec"]["containers"]

      assert %{"name" => "PGCHANNELBINDING", "value" => Atom.to_string(binding)} in container[
               "env"
             ]
    end
  end

  test "pulls with the credentials the keeper pulls with in ehos-data" do
    pod =
      ProvisionJob.job(
        @binding,
        @entry,
        settings(%{data_pull_secrets: ["ehos-pull"]}),
        @copies,
        @checked
      )[
        "spec"
      ]["template"]["spec"]

    assert pod["imagePullSecrets"] == [%{"name" => "ehos-pull"}]
  end

  test "is named anew when a password, the image or where the database is changes" do
    name = ProvisionJob.name(@binding, @entry, settings(), @copies, @checked)

    assert String.length(name) <= 63
    assert ProvisionJob.name(@binding, @entry, settings(), @copies, @checked) == name

    refute ProvisionJob.name(@binding, @entry, settings(), %{@copies | app: "uid-2"}, @checked) ==
             name

    refute ProvisionJob.name(
             @binding,
             %{@entry | host: "b.example.com"},
             settings(),
             @copies,
             @checked
           ) ==
             name

    # D-240: a channel binding the installer lowers, or raises again, runs it with the new value.
    refute ProvisionJob.name(
             @binding,
             %{@entry | channel_binding: :disable},
             settings(),
             @copies,
             @checked
           ) ==
             name

    refute ProvisionJob.name(@binding, @entry, settings(%{image: "other"}), @copies, @checked) ==
             name

    # #1720: a check that signed in with another CA or role runs it again.
    refute ProvisionJob.name(@binding, @entry, settings(), @copies, %{@checked | role: "other"}) ==
             name

    refute ProvisionJob.name(@binding, @entry, settings(), @copies, %{
             @checked
             | ca_digest: String.duplicate("d", 64)
           }) == name

    # #1737: each deployment of the binding runs one, so a schema dropped by hand is seen.
    refute ProvisionJob.name(
             %{@binding | decision: "another"},
             @entry,
             settings(),
             @copies,
             @checked
           ) ==
             name

    long = %{@binding | application: String.duplicate("a", 63)}
    assert String.length(ProvisionJob.name(long, @entry, settings(), @copies, @checked)) <= 63
  end

  test "says, after the passwords and what the check signed in with, that the binding's data is dropped with it and was ready before" do
    binding = %{@binding | reclaim: true, data_ready: true}

    env =
      hd(
        ProvisionJob.job(binding, @entry, settings(), @copies, @checked)["spec"]["template"][
          "spec"
        ][
          "containers"
        ]
      )["env"]

    assert Enum.take(env, -3) == [
             %{"name" => "EHOS_CHECKED_ROLE", "value" => "ehos_managing"},
             %{"name" => "EHOS_RECLAIM", "value" => "delete"},
             %{"name" => "EHOS_DATA_READY", "value" => "true"}
           ]

    refute ProvisionJob.name(binding, @entry, settings(), @copies, @checked) ==
             ProvisionJob.name(@binding, @entry, settings(), @copies, @checked)
  end

  # D-224: the code server looks for a module in the working directory and in $ERL_LIBS before the
  # release's lib/. Both Jobs run in the image's /app, its WORKDIR, which root owns, read-only.
  test "provisions and removes in the release's own directory, on a read-only root filesystem, with no code path of its own" do
    for job <- [
          ProvisionJob.job(@binding, @entry, settings(), @copies, @checked),
          ProvisionJob.removal_job(@binding, @entry, settings(), :before_reclaim, "uid-1")
        ] do
      [container] = job["spec"]["template"]["spec"]["containers"]

      refute Map.has_key?(job["spec"]["template"]["spec"], "initContainers")
      assert container["securityContext"]["readOnlyRootFilesystem"] == true
      assert Map.take(container, ["workingDir", "envFrom"]) == %{}
      refute Enum.any?(container["env"], &(&1["name"] =~ @code_path_variables))
      refute Enum.any?(container["volumeMounts"], &(&1["mountPath"] =~ ~r{\A/app(/|\z)}))
    end
  end

  # D-170: the same command and pod, asked to remove, with no role's password, nor what a check
  # signed in with.
  test "removes as the managing role, with the binding's names and no password of its roles" do
    job = ProvisionJob.removal_job(@binding, @entry, settings(), :before_reclaim, "uid-1")
    [container] = job["spec"]["template"]["spec"]["containers"]
    provisioning = ProvisionJob.job(@binding, @entry, settings(), @copies, @checked)
    [provisions] = provisioning["spec"]["template"]["spec"]["containers"]

    assert container["command"] == provisions["command"]
    assert job["metadata"]["labels"] == provisioning["metadata"]["labels"]

    assert container["env"] ==
             Enum.take(provisions["env"], length(provisions["env"]) - 4) ++
               [%{"name" => "EHOS_ACTION", "value" => "remove"}]

    # One prefix for the application's Jobs, so each waits for the other's; a name apart for each.
    name = job["metadata"]["name"]

    after_reclaim =
      ProvisionJob.removal_name(@binding, @entry, settings(), :after_reclaim, "uid-1")

    again = ProvisionJob.removal_name(@binding, @entry, settings(), :before_reclaim, "uid-2")
    prefix = String.replace(provisioning["metadata"]["name"], ~r/[0-9a-f]{10}\z/, "")

    assert String.starts_with?(name, prefix)
    assert String.starts_with?(after_reclaim, prefix)

    lowered =
      ProvisionJob.removal_name(
        @binding,
        %{@entry | channel_binding: :prefer},
        settings(),
        :before_reclaim,
        "uid-1"
      )

    assert Enum.uniq([name, after_reclaim, again, lowered, provisioning["metadata"]["name"]])
           |> length() == 5

    assert String.length(name) <= 63
  end
end
