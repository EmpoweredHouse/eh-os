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
  The application's manifest, read as YAML, with `image` in place of `#{@placeholder}` in every
  container and init container, as one JSON `List` for `kubectl apply`.

  kubectl receives exactly the objects checked here, so no container can run an image other than
  `image` however the YAML is written. A manifest is refused when any container names something
  other than the placeholder, when none does, and when it cannot be read.

      iex> {:ok, json} = Ehos.Dev.Ledger.render("containers:\\n  - image: LEDGER_IMAGE\\n", "r@sha256:ab")
      iex> Jason.decode!(json)
      %{"apiVersion" => "v1", "kind" => "List", "items" => [%{"containers" => [%{"image" => "r@sha256:ab"}]}]}
  """
  @spec render(String.t(), String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def render(manifest, image) do
    with {:ok, documents} <- read(manifest),
         {items, count} when count > 0 <-
           Enum.map_reduce(documents, 0, &set_images(&1, &2, image)) do
      {:ok, Jason.encode!(%{"apiVersion" => "v1", "kind" => "List", "items" => items})}
    else
      {:error, _message} = error -> error
      {_items, 0} -> {:error, "#{@manifest} names no image #{@placeholder}"}
    end
  catch
    {:not_placeholder, other} ->
      {:error,
       "#{@manifest} has a container whose image is #{inspect(other)}, not #{@placeholder}"}
  end

  defp read(manifest) do
    case YamlElixir.read_all_from_string(manifest, merge_anchors: true) do
      {:ok, documents} -> {:ok, Enum.reject(documents, &is_nil/1)}
      {:error, error} -> {:error, "#{@manifest} is not valid YAML: #{Exception.message(error)}"}
    end
  end

  # Walks a document, putting `image` in every container and init container, and counting them.
  defp set_images(%{} = map, count, image) do
    {pairs, count} =
      Enum.map_reduce(map, count, fn
        {key, containers}, count when key in ["containers", "initContainers"] ->
          {containers, count} = containers |> List.wrap() |> set_container_images(count, image)
          {{key, containers}, count}

        {key, value}, count ->
          {value, count} = set_images(value, count, image)
          {{key, value}, count}
      end)

    {Map.new(pairs), count}
  end

  defp set_images(list, count, image) when is_list(list),
    do: Enum.map_reduce(list, count, &set_images(&1, &2, image))

  defp set_images(scalar, count, _image), do: {scalar, count}

  defp set_container_images(containers, count, image) do
    Enum.map_reduce(containers, count, fn
      %{"image" => @placeholder} = container, count ->
        {%{container | "image" => image}, count + 1}

      %{} = container, _count ->
        throw({:not_placeholder, container["image"]})

      other, _count ->
        throw({:not_placeholder, other})
    end)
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

  # kubectl applies a directory's files in the order of their names, and a List's items in order:
  # the namespace comes first, in the application's manifest, then the CA's ConfigMap in it.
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
      File.write!(Path.join(dir, "1-ledger.json"), manifest)
      File.write!(Path.join(dir, "2-ehos-ca.json"), Jason.encode!(config_map))
      Cluster.kubectl(cluster, runner, ["apply", "-f", dir])
    end)
  end

  defp wait(cluster, runner, progress) do
    progress.("Waiting for ledger's database and for ledger")

    with :ok <-
           Cluster.kubectl(cluster, runner, [
             "-n",
             @namespace,
             "wait",
             "--for=condition=Ready",
             "cluster.postgresql.cnpg.io/ledger-db",
             "--timeout=5m"
           ]) do
      Cluster.kubectl(cluster, runner, [
        "-n",
        @namespace,
        "rollout",
        "status",
        "deployment/ledger",
        "--timeout=5m"
      ])
    end
  end
end
