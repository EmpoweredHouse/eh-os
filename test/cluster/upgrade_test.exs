defmodule Ehos.Cluster.UpgradeTest do
  # D-92, #422: CI's Cluster job installs the newest EHOS release (`mix ehos.cluster up
  # --from-release newest`), then the build under test over it. This reads that history back from
  # the Helm release, and the person the release invited from the database the build migrated.
  # Only on such a cluster: `EHOS_CLUSTER_FROM_RELEASE` lets the tag in (test/test_helper.exs).
  use Ehos.ClusterCase, async: true

  alias Ehos.Dev.Cluster

  @moduletag :from_release

  # Runs in the governance container, as a release command does: when the administrator the
  # release invited was made, and whether they are the platform's administrator still.
  @probe """
  Application.load(:ehos)

  {:ok, _, _} =
    Ecto.Migrator.with_repo(Ehos.Repo, fn repo ->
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
    {release, after_release} =
      case revisions
           |> Enum.map(&{&1, values!(&1["revision"])})
           |> Enum.drop_while(fn {_revision, values} -> not is_map(values["installed"]) end) do
        [{release, _values} | after_release] ->
          {release, after_release}

        [] ->
          flunk(
            "No revision of the Helm release recorded a release of EHOS: the cluster was not " <>
              "made with `mix ehos.cluster up --from-release`"
          )
      end

    assert %{"version" => version, "image" => "ghcr.io/empoweredhouse/ehos@sha256:" <> _} =
             values!(release["revision"])["installed"]

    assert {:ok, _version} = Version.parse(version)
    assert [{build, build_values} | _] = after_release
    refute Map.has_key?(build_values, "installed")
    assert build_values["image"]["repository"] =~ "k3d-ehos-registry.localhost"

    output =
      kubectl!([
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
