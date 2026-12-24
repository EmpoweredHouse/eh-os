defmodule Ehos.Cluster.UpgradeTest do
  # D-92, #422: CI's Cluster job installs the newest EHOS release (`mix ehos.cluster up
  # --from-release newest`), then the build under test over it. This reads that history back from
  # the Helm release, and the person the release invited from the database the build migrated.
  # Only on such a cluster, which EHOS_CLUSTER_FROM_RELEASE says: on another it is skipped, since
  # `--only cluster` runs a test whatever else excludes it.
  use Ehos.ClusterCase, async: true

  alias Ehos.Dev.Cluster

  if System.get_env("EHOS_CLUSTER_FROM_RELEASE") in [nil, ""] do
    @moduletag skip:
                 "the cluster was not made with `mix ehos.cluster up --from-release`: set " <>
                   "EHOS_CLUSTER_FROM_RELEASE=1 on one that was"
  end

  # Runs in the governance container, as a release command does: when the administrator the
  # release invited was made, and whether they are the platform's administrator still.
  @probe """
  Application.load(:ehos)

  {:ok, _, _} =
    Ecto.Migrator.with_repo(Ehos.Repo, fn repo ->
      #{database_awaited()}

      %{rows: rows} =
        repo.query!(
          "SELECT p.inserted_at, count(b.id) FROM people p " <>
            "LEFT JOIN role_bindings b ON b.principal_id = p.id " <>
            "AND b.role = 'ehos.administrator' AND b.application_id IS NULL " <>
            "WHERE p.email = 'administrator@ledger.test' GROUP BY p.inserted_at"
        )

      for [inserted_at, bindings] <- rows,
          do: IO.puts("administrator=" <> NaiveDateTime.to_iso8601(inserted_at) <> "Z," <> to_string(bindings))
    end)
  """

  test "the build upgraded the newest release, and the person it invited is still the administrator" do
    revisions = helm!(["history", "ehos", "--output", "json"]) |> Jason.decode!()
    assert %{"status" => "deployed"} = List.last(revisions)

    # The release's revision recorded what it installs; the build's records nothing (D-92).
    # Helm keeps ten revisions, so on a developer's cluster deployed more often the release's
    # may be gone.
    {release, after_release} =
      case Enum.drop_while(revisions, &(not is_map(values!(&1["revision"])["installed"]))) do
        [release | after_release] ->
          {release, after_release}

        [] ->
          flunk(
            "No revision of the Helm release recorded a release of EHOS: the cluster was not " <>
              "made with `mix ehos.cluster up --from-release`, or Helm pruned that revision"
          )
      end

    assert %{"version" => version, "image" => "ghcr.io/empoweredhouse/ehos@sha256:" <> _} =
             values!(release["revision"])["installed"]

    assert {:ok, _version} = Version.parse(version)
    assert [build | _] = after_release
    build_values = values!(build["revision"])
    refute Map.has_key?(build_values, "installed")
    assert build_values["image"]["repository"] =~ "k3d-ehos-registry.localhost"

    output =
      kubectl_stdout!([
        "--namespace",
        namespace(),
        "exec",
        "deploy/ehos-governance",
        "--container",
        "governance",
        "--",
        "/app/bin/ehos",
        "eval",
        @probe
      ])

    assert ["administrator=" <> found] =
             output
             |> String.split("\n")
             |> Enum.filter(&String.starts_with?(&1, "administrator="))

    [inserted_at, bindings] = String.split(found, ",")
    {:ok, inserted_at, 0} = DateTime.from_iso8601(inserted_at)
    {:ok, upgraded_at, _offset} = DateTime.from_iso8601(build["updated"])

    # Invited by the release, before the build was installed over it, and kept by its migrations.
    assert DateTime.compare(inserted_at, upgraded_at) == :lt
    assert bindings == "1"
  end

  defp values!(revision),
    do:
      helm!(["get", "values", "ehos", "--revision", "#{revision}", "--output", "json"])
      |> Jason.decode!()
      |> Kernel.||(%{})

  defp helm!(args) do
    {output, 0} =
      System.cmd(
        "helm",
        args ++ ["--namespace", namespace(), "--kube-context", Cluster.context(cluster())],
        stderr_to_stdout: false
      )

    output
  end
end
