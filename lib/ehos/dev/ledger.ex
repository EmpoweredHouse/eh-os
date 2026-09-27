defmodule Ehos.Dev.Ledger do
  @moduledoc """
  The application Stage 4's closing test runs beside EHOS on the local cluster: `ledger`, built on
  `ehos-contract` with `eh_os_contract_auth`, from `test/apps/ledger`.

  `deploy/1` builds its image, pushes it to the cluster's registry, and applies
  `test/apps/ledger/deploy/ledger.yaml` with that image's digest, beside a ConfigMap holding the
  certificate of the cluster's CA, which the application trusts EHOS's address with (D-45). It
  waits until the application's database and the application are ready.

  The application runs in the namespace `ledger-staging` as `ledger/staging`: its manifest is
  `test/support/fixtures/manifests/ledger.json`, which the closing test submits to EHOS.
  """

  alias Ehos.Dev.Cluster
  alias Ehos.Dev.CommandRunner
  alias Ehos.Dev.TmpDir

  @source "test/apps/ledger"
  @manifest "test/apps/ledger/deploy/ledger.yaml"
  @namespace "ledger-staging"
  @placeholder "LEDGER_IMAGE"
  # The placeholder as an image field: its name alone also appears in the manifest's comments.
  @image_field "image: " <> @placeholder

  @doc "The namespace the application runs in."
  @spec namespace() :: String.t()
  def namespace, do: @namespace

  @doc """
  Builds the application's image and deploys it to the cluster, which must exist and run EHOS.

  Options: `:runner`, `:config` and `:progress`, as for `Ehos.Dev.Cluster.up/1`.
  """
  @spec deploy(keyword()) :: {:ok, String.t()} | {:error, String.t()}
  # The files read are this repository's own, at fixed paths; this runs only in `mix ehos.*` tasks
  # and the cluster tests.
  # sobelow_skip ["Traversal.FileModule"]
  def deploy(opts \\ []) do
    cluster =
      opts
      |> Keyword.get_lazy(:config, fn -> File.read!(Cluster.config_file()) end)
      |> Cluster.parse_config()

    runner = Keyword.get(opts, :runner, CommandRunner.System)
    progress = Keyword.get(opts, :progress, fn _line -> :ok end)

    with :ok <- Cluster.require_cluster(opts),
         {:ok, ca} <- Cluster.ca_certificate(opts),
         :ok <- fetch_dependencies(runner, progress),
         {:ok, digest} <-
           Cluster.build_and_push(cluster, "ledger", @source, runner: runner, progress: progress),
         {:ok, manifest} <- render(File.read!(@manifest), image(cluster, digest)),
         :ok <- apply_manifests(cluster, runner, progress, manifest, ca),
         :ok <- wait(cluster, runner, progress) do
      {:ok, "ledger is running in #{@namespace} (image #{digest})"}
    end
  end

  @doc """
  The application's manifest with every `image: #{@placeholder}` naming `image` instead. A
  manifest without that field is refused, so a renamed image cannot leave the cluster running an
  old one.

      iex> Ehos.Dev.Ledger.render("image: LEDGER_IMAGE\\n", "registry:5111/ledger@sha256:ab")
      {:ok, "image: registry:5111/ledger@sha256:ab\\n"}
  """
  @spec render(String.t(), String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def render(manifest, image) do
    if String.contains?(manifest, @image_field),
      do: {:ok, String.replace(manifest, @image_field, "image: " <> image)},
      else: {:error, "#{@manifest} names no image #{@placeholder}"}
  end

  # `ehos-contract` is a private repository, so its packages are fetched here, with this
  # machine's Git credentials, and the image is built from them without reaching GitHub. When
  # they are already fetched at the locked commits, nothing is fetched (CI's `Cluster` job fetches
  # them in a step of its own, with a token that may read that repository only).
  defp fetch_dependencies(runner, progress) do
    progress.("Fetching ledger's dependencies (#{@source})")

    case runner.run_in(@source, "mix", ["deps.get", "--only", "prod"]) do
      {_output, 0} ->
        :ok

      {:error, :not_found} ->
        {:error, "`mix` is not on the PATH"}

      {output, status} ->
        {:error, "`mix deps.get` failed with exit status #{status}:\n" <> output}
    end
  end

  defp image(cluster, digest), do: "#{cluster.registry}:#{cluster.registry_port}/ledger@#{digest}"

  # kubectl applies a directory's files in the order of their names: the namespace comes first,
  # in the application's manifest, then the CA's ConfigMap in it.
  # Written into a fresh temporary directory under fixed names, never a path from input.
  # sobelow_skip ["Traversal.FileModule"]
  defp apply_manifests(cluster, runner, progress, manifest, ca) do
    progress.("Deploying ledger to #{@namespace}")

    config_map = %{
      "apiVersion" => "v1",
      "kind" => "ConfigMap",
      "metadata" => %{"name" => "ehos-ca", "namespace" => @namespace},
      "data" => %{"ca.crt" => ca}
    }

    TmpDir.with_tmp_dir("ehos-ledger", fn dir ->
      File.write!(Path.join(dir, "1-ledger.yaml"), manifest)
      File.write!(Path.join(dir, "2-ehos-ca.json"), Jason.encode!(config_map))
      kubectl(cluster, runner, ["apply", "-f", dir])
    end)
  end

  defp wait(cluster, runner, progress) do
    progress.("Waiting for ledger's database and for ledger")

    with :ok <-
           kubectl(cluster, runner, [
             "-n",
             @namespace,
             "wait",
             "--for=condition=Ready",
             "cluster.postgresql.cnpg.io/ledger-db",
             "--timeout=5m"
           ]) do
      kubectl(cluster, runner, [
        "-n",
        @namespace,
        "rollout",
        "status",
        "deployment/ledger",
        "--timeout=5m"
      ])
    end
  end

  defp kubectl(cluster, runner, args) do
    case runner.run("kubectl", ["--context", Cluster.context(cluster) | args]) do
      {_output, 0} -> :ok
      {:error, :not_found} -> {:error, "`kubectl` is not installed. Run `mix ehos.doctor`"}
      {output, status} -> {:error, "`kubectl` failed with exit status #{status}:\n" <> output}
    end
  end
end
