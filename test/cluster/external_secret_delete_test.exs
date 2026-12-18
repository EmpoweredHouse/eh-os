defmodule Ehos.Cluster.ExternalSecretDeleteTest do
  # D-192, ehos-tools T-58: `ehosctl resources remove-database` deletes the Secret of a database's
  # managing role only at the uid and version it read before its install, so a Secret written
  # since, such as another command's for a database of the same name, is kept. The installer's
  # delete sends those preconditions as the body of `kubectl delete --raw`; this test shows that
  # kubectl sends the body and that the API server refuses the delete at a stale version. It does
  # the same for the command ehosctl prints for a person to run, which reads the body from stdin.
  #
  # Async: it writes one Secret of its own name in ehos-data, which nothing else reads.
  use Ehos.ClusterCase, async: true

  alias Ehos.ClusterRelease
  alias EhosPlatform.ExternalDatabases
  alias EhosPlatform.Install
  alias EhosPlatform.Shell

  @moduletag evidence: "D-192"
  @moduletag :tmp_dir

  @installation "secret-delete"
  @database "delete-check"

  setup %{tmp_dir: home} do
    on_exit(fn ->
      kubectl([
        "-n",
        ExternalDatabases.namespace(),
        "delete",
        "secret",
        ExternalDatabases.secret_name(@database),
        "--ignore-not-found"
      ])
    end)

    %{opts: [home: home, name: @installation, server_command: "mix ehos.cluster"]}
  end

  test "deletes the Secret only at the version read before the install", %{opts: opts} do
    kubeconfig!(opts[:home])
    created!(opts[:home])

    assert {:ok, first} = Install.external_secret(opts, @database)
    changed!()

    assert Install.delete_external_secret(opts, @database, first) ==
             {:ok, {:kept, "it changed since ehosctl read it"}}

    assert present?()

    assert {:ok, again} = Install.external_secret(opts, @database)
    assert Install.delete_external_secret(opts, @database, again) == {:ok, :deleted}
    refute present?()
  end

  test "the delete ehosctl prints is refused at a stale version and done at the version read", %{
    opts: opts
  } do
    kubeconfig = kubeconfig!(opts[:home])
    created!(opts[:home])

    assert {:ok, first} = Install.external_secret(opts, @database)
    changed!()

    assert {output, status} = by_hand(kubeconfig, first)
    assert status != 0
    assert output =~ "(Conflict)"
    assert present?()

    assert {:ok, again} = Install.external_secret(opts, @database)
    assert {_output, 0} = by_hand(kubeconfig, again)
    refute present?()
  end

  # The kubeconfig the tunnel writes for an installation: the test cluster's, under the context
  # `ehos-<installation>` the installer names.
  defp kubeconfig!(home) do
    path = Path.join([home, @installation, "kubeconfig"])
    File.mkdir_p!(Path.dirname(path))

    File.write!(
      path,
      kubectl!(["config", "view", "--raw", "--minify", "--flatten"])
    )

    {_output, 0} =
      System.cmd(
        "kubectl",
        [
          "--kubeconfig",
          path,
          "config",
          "rename-context",
          ClusterRelease.context(),
          "ehos-" <> @installation
        ],
        stderr_to_stdout: true
      )

    path
  end

  defp created!(home) do
    file = Path.join(home, "secret.json")

    File.write!(
      file,
      JSON.encode!(ExternalDatabases.secret(@database, "owner", "not-a-password"))
    )

    kubectl!(["create", "-f", file])
  end

  # Any write moves the Secret's version, as another command's write for the same name would.
  defp changed! do
    kubectl!([
      "-n",
      ExternalDatabases.namespace(),
      "annotate",
      "secret",
      ExternalDatabases.secret_name(@database),
      "ehos.empowered.house/delete-check=changed",
      "--overwrite"
    ])
  end

  defp present? do
    case kubectl([
           "-n",
           ExternalDatabases.namespace(),
           "get",
           "secret",
           ExternalDatabases.secret_name(@database),
           "-o",
           "name"
         ]) do
      {_output, 0} -> true
      {output, _status} -> if output =~ "NotFound", do: false, else: flunk(output)
    end
  end

  # The form `ehosctl` prints when the Lease is lost after Helm: the DeleteOptions on stdin.
  defp by_hand(kubeconfig, held) do
    options =
      JSON.encode!(%{
        "apiVersion" => "v1",
        "kind" => "DeleteOptions",
        "preconditions" => %{
          "uid" => held["metadata"]["uid"],
          "resourceVersion" => held["metadata"]["resourceVersion"]
        }
      })

    path =
      "/api/v1/namespaces/#{ExternalDatabases.namespace()}/secrets/" <>
        ExternalDatabases.secret_name(@database)

    System.cmd(
      "sh",
      [
        "-c",
        "printf '%s' #{Shell.word(options)} | kubectl --kubeconfig #{Shell.word(kubeconfig)} " <>
          "--context #{Shell.word("ehos-" <> @installation)} delete --raw #{Shell.word(path)} -f -"
      ],
      stderr_to_stdout: true
    )
  end
end
