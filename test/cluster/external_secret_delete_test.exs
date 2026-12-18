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

  alias Ehos.Dev.Cluster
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

    assert {:ok, again} = Install.external_secret(opts, @database)
    assert held() == %{secret: secret(), uid: uid(first), version: version(again)}
    assert Install.delete_external_secret(opts, @database, again) == {:ok, :deleted}
    assert held() == {:absent, secret()}
  end

  test "the delete ehosctl prints is refused at a stale version and done at the version read", %{
    opts: opts
  } do
    kubeconfig = kubeconfig!(opts[:home])
    created!(opts[:home])

    assert {:ok, first} = Install.external_secret(opts, @database)
    changed!()

    assert {[error], 1} = by_hand(kubeconfig, first)
    assert error =~ "(Conflict)"
    assert {:ok, again} = Install.external_secret(opts, @database)
    assert held() == %{secret: secret(), uid: uid(first), version: version(again)}
    assert by_hand(kubeconfig, again) == {[], 0}
    assert held() == {:absent, secret()}
  end

  # The kubeconfig the tunnel writes for an installation: the test cluster's, under the context
  # `ehos-<installation>` the installer names.
  defp kubeconfig!(home) do
    path = Path.join([home, @installation, "kubeconfig"])
    # It holds the cluster's admin key, as the tunnel's own does.
    File.mkdir_p!(Path.dirname(path))
    File.chmod!(Path.dirname(path), 0o700)

    File.write!(
      path,
      kubectl!(["config", "view", "--raw", "--minify", "--flatten"])
    )

    File.chmod!(path, 0o600)

    {_output, 0} =
      System.cmd(
        "kubectl",
        [
          "--kubeconfig",
          path,
          "config",
          "rename-context",
          Cluster.context(cluster()),
          "ehos-" <> @installation
        ],
        stderr_to_stdout: true
      )

    path
  end

  # A run killed before its on_exit leaves the Secret on a cluster that is kept.
  defp created!(home) do
    kubectl([
      "-n",
      ExternalDatabases.namespace(),
      "delete",
      "secret",
      ExternalDatabases.secret_name(@database),
      "--ignore-not-found"
    ])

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

  # The Secret's uid and version, never its data, so a failed assert says what was there.
  defp held do
    case kubectl([
           "-n",
           ExternalDatabases.namespace(),
           "get",
           "secret",
           ExternalDatabases.secret_name(@database),
           "-o",
           "jsonpath={.metadata.uid} {.metadata.resourceVersion}"
         ]) do
      {output, 0} ->
        [uid, version] = String.split(output)
        %{secret: secret(), uid: uid, version: version}

      {output, status} ->
        if output =~ "NotFound",
          do: {:absent, secret()},
          else: flunk("kubectl get secret #{secret()} exited #{status}:\n#{output}")
    end
  end

  defp secret,
    do: "#{ExternalDatabases.namespace()}/#{ExternalDatabases.secret_name(@database)}"

  defp uid(held), do: held["metadata"]["uid"]
  defp version(held), do: held["metadata"]["resourceVersion"]

  # The form `ehosctl` prints when the Lease is lost after Helm, ehos-tools'
  # `Ehosctl.KubectlDelete.command/3`, copied since eh-os does not depend on ehosctl: the
  # DeleteOptions on stdin. A delete prints the Secret with its data, which is never said.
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

    {output, status} =
      System.cmd(
        "sh",
        [
          "-c",
          "printf '%s' #{Shell.word(options)} | kubectl --kubeconfig #{Shell.word(kubeconfig)} " <>
            "--context #{Shell.word("ehos-" <> @installation)} delete --raw #{Shell.word(path)} " <>
            "-f -"
        ],
        stderr_to_stdout: true
      )

    {output |> String.split("\n") |> Enum.filter(&(&1 =~ "Error from server")), status}
  end
end
