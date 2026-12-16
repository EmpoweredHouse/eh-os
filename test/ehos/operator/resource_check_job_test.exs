defmodule Ehos.Operator.ResourceCheckJobTest do
  # D-170: the check Job of a database outside the installation, as admission admits it in
  # ehos-data, and the overlap of its ranges with the cluster's own.
  use ExUnit.Case, async: true

  alias Ehos.Operator.{ClusterRanges, ResourceCheckJob}

  @moduletag evidence: "D-170"

  doctest ResourceCheckJob
  doctest ClusterRanges

  @entry %{
    version: 17,
    host: "billing-db.example.com",
    port: 6432,
    database: "ehos",
    address_ranges: ["10.20.0.0/24"],
    managing_role_secret: "billing-db-managing-role",
    administrator_role: nil,
    gone: false,
    channel_binding: :require
  }

  @started ~U[2026-11-17 10:00:00Z]

  defp settings(changes \\ %{}), do: Map.merge(Ehos.OperatorSettings.environment(), changes)

  test "runs EHOS's image in ehos-data as the managing role, from the chart's values alone" do
    job = ResourceCheckJob.job("billing-db", "uid-1", @entry, 3, @started, settings())
    %{"spec" => %{"template" => %{"metadata" => template, "spec" => pod}}} = job
    [container] = pod["containers"]

    assert job["metadata"]["namespace"] == "ehos-data"
    assert job["metadata"]["labels"] == %{"ehos.empowered.house/resource-check" => "billing-db"}
    assert template["labels"] == job["metadata"]["labels"]

    assert job["metadata"]["annotations"] == %{
             "ehos.empowered.house/generation" => "3",
             "ehos.empowered.house/object-uid" => "uid-1"
           }

    assert pod["automountServiceAccountToken"] == false
    refute Map.has_key?(pod, "initContainers")
    refute Map.has_key?(pod, "imagePullSecrets")
    assert container["image"] == settings().image
    assert container["command"] == ["/app/bin/ehos", "eval", "Ehos.Operator.ResourceCheck.run()"]

    assert container["env"] == [
             %{"name" => "EHOS_ROLE", "value" => "operator"},
             %{"name" => "PGHOST", "value" => "billing-db.example.com"},
             %{"name" => "PGPORT", "value" => "6432"},
             %{"name" => "PGDATABASE", "value" => "ehos"},
             %{
               "name" => "PGUSER",
               "valueFrom" => %{
                 "secretKeyRef" => %{"name" => "billing-db-managing-role", "key" => "username"}
               }
             },
             %{
               "name" => "PGPASSWORD",
               "valueFrom" => %{
                 "secretKeyRef" => %{"name" => "billing-db-managing-role", "key" => "password"}
               }
             },
             %{"name" => "PGSSLROOTCERT", "value" => "/etc/ehos/resource-ca/ca.crt"},
             %{"name" => "PGCHANNELBINDING", "value" => "require"},
             %{"name" => "EHOS_RESOURCE_VERSION", "value" => "17"}
           ]

    assert pod["volumes"] == [
             %{"name" => "resource-ca", "configMap" => %{"name" => "ehos-data-ca-billing-db"}},
             %{"name" => "tmp", "emptyDir" => %{"sizeLimit" => settings().tmp_size_limit}}
           ]
  end

  # D-224, D-243: the code server looks for a module in the working directory first. The Job runs
  # in the image's /app, its WORKDIR, which root owns, read-only, with no variable for each Service
  # in the namespace; the test above holds its whole environment.
  test "checks in the release's own directory, on a read-only root filesystem" do
    job = ResourceCheckJob.job("billing-db", "uid-1", @entry, 3, @started, settings())
    [container] = job["spec"]["template"]["spec"]["containers"]

    refute Map.has_key?(job["spec"]["template"]["spec"], "initContainers")
    assert job["spec"]["template"]["spec"]["enableServiceLinks"] == false
    assert container["securityContext"]["readOnlyRootFilesystem"] == true
    assert Map.take(container, ["workingDir", "envFrom"]) == %{}
    refute Enum.any?(container["volumeMounts"], &(&1["mountPath"] =~ ~r{\A/app(/|\z)}))
  end

  # D-240: the entry's value, which admission holds to the chart's. The check tries require first.
  test "gives the Job the entry's channel binding" do
    for binding <- [:prefer, :disable] do
      entry = %{@entry | channel_binding: binding}
      job = ResourceCheckJob.job("billing-db", "uid-1", entry, 3, @started, settings())
      [container] = job["spec"]["template"]["spec"]["containers"]

      assert %{"name" => "PGCHANNELBINDING", "value" => Atom.to_string(binding)} in container[
               "env"
             ]
    end
  end

  test "names the administrator's role, and the keeper's pull credentials, when there are" do
    entry = %{@entry | administrator_role: "alice@example.com"}
    settings = settings(%{data_pull_secrets: ["ehos-pull-credential"]})
    job = ResourceCheckJob.job("billing-db", "uid-1", entry, 1, @started, settings)
    pod = job["spec"]["template"]["spec"]

    assert List.last(hd(pod["containers"])["env"]) ==
             %{"name" => "EHOS_ADMINISTRATOR_ROLE", "value" => "alice@example.com"}

    assert pod["imagePullSecrets"] == [%{"name" => "ehos-pull-credential"}]
  end

  test "is a Job of its own for each check, within a Job's 63 characters" do
    long = String.duplicate("a", 50)
    first = ResourceCheckJob.name(long, 1, @started)

    assert String.length(first) <= 63
    refute first == ResourceCheckJob.name(long, 1, DateTime.add(@started, 3600))
    refute first == ResourceCheckJob.name(long, 2, @started)
  end

  test "a range overlaps a cluster's range that holds it, or that it holds" do
    owned = [{"10.42.0.0/16", "the pods"}, {"192.168.1.2/32", "the node"}]

    assert ClusterRanges.overlaps(["10.42.7.0/24"], owned) == [{"10.42.7.0/24", "the pods"}]
    assert ClusterRanges.overlaps(["192.168.1.0/28"], owned) == [{"192.168.1.0/28", "the node"}]
    assert ClusterRanges.overlaps(["10.43.0.0/24", "192.168.1.16/28"], owned) == []
  end
end
