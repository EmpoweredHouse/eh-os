defmodule Ehos.Dev.Ledger do
  @moduledoc """
  Deploys the application the closing tests run beside EHOS on the local cluster: `ledger`,
  built on `ehos-contract` with `eh_os_contract_auth`, from `test/apps/ledger`.

  `deploy/1` builds its image, pushes it to the cluster's registry, and applies
  `test/apps/ledger/deploy/ledger.yaml` with that image's digest, beside a ConfigMap holding the
  certificate of the cluster's CA, which the application trusts EHOS's address with (D-45). It
  waits until the application's database and the application are ready.

  The application runs in the namespace `ledger-staging` as `ledger/staging`: its manifest is
  `test/support/fixtures/manifests/ledger.json`, which the closing test submits to EHOS.
  """

  alias Ehos.Dev.Cluster
  alias EhosPlatform.CommandRunnerImpl
  alias EhosPlatform.TmpDir

  @source "test/apps/ledger"
  @manifest "test/apps/ledger/deploy/ledger.yaml"
  @namespace "ledger-staging"
  @placeholder "LEDGER_IMAGE"
  @container_lists ["containers", "initContainers", "ephemeralContainers"]

  @doc "The namespace the application runs in."
  @spec namespace() :: String.t()
  def namespace, do: @namespace

  @doc """
  Builds the application's image and deploys it to the cluster, which must exist and run EHOS.

  Options: `:runner`, `:config` and `:progress`, as for `Ehos.Dev.Cluster.up/1`.
  """
  @spec deploy(keyword()) :: {:ok, String.t()} | {:error, EhosPlatform.Failure.message()}
  # The files read are this repository's own, at fixed paths; this runs only in `mix ehos.*` tasks
  # and the cluster tests.
  # sobelow_skip ["Traversal.FileModule"]
  def deploy(opts \\ []) do
    cluster =
      opts
      |> Keyword.get_lazy(:config, fn -> File.read!(Cluster.config_file()) end)
      |> Cluster.parse_config()

    runner = Keyword.get(opts, :runner, CommandRunnerImpl)
    progress = Keyword.get(opts, :progress, fn _event -> :ok end)

    with :ok <- Cluster.require_cluster(opts),
         {:ok, ca} <- Cluster.ca_certificate(opts),
         :ok <- fetch_dependencies(runner, progress),
         {:ok, digest} <-
           Cluster.build_and_push(cluster, "ledger", Ehos.Dev.path(@source),
             runner: runner,
             progress: progress
           ),
         {:ok, manifest} <- render(File.read!(Ehos.Dev.path(@manifest)), image(cluster, digest)),
         :ok <- apply_manifests(cluster, runner, progress, manifest, ca),
         :ok <- wait(cluster, runner, progress) do
      {:ok, "ledger is running in #{@namespace} (image #{digest})"}
    end
  end

  @doc """
  The application's manifest, read as YAML, with `image` in place of `#{@placeholder}` in every
  container, init container and ephemeral container, as one JSON `List` for `kubectl apply`.

  kubectl receives exactly the objects checked here, as this module's YAML reader reads them. A
  manifest is refused when any of those containers, wherever it is declared, names something
  other than the placeholder or is not a map; when a list of them is neither a list nor empty;
  when none names the placeholder; when a document is not a Kubernetes object with a non-empty
  `apiVersion` and `kind`; when any key is not a string, since JSON would write it as one; when a
  value cannot be written as JSON; and when it cannot be read. Empty documents are left out.
  Other image fields, such as CloudNativePG's `imageName`, are not containers and are left as
  they are.

  The reader is yaml_elixir's, not kubectl's, and differs from it on what the manifest does not
  use: merge keys (`<<`) may override an explicit key, an alias to a flow collection reads as its
  first scalar, and scalars follow YAML 1.2 (the manifest's header says how to write them).

      iex> manifest = "apiVersion: v1\\nkind: Pod\\nspec:\\n  containers:\\n    - image: LEDGER_IMAGE\\n"
      iex> {:ok, json} = Ehos.Dev.Ledger.render(manifest, "r@sha256:ab")
      iex> get_in(Jason.decode!(json), ["items", Access.at(0), "spec", "containers"])
      [%{"image" => "r@sha256:ab"}]
  """
  @spec render(String.t(), String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def render(manifest, image) do
    with {:ok, documents} <- read(manifest),
         {items, count} when count > 0 <-
           Enum.map_reduce(documents, 0, &set_images(&1, &2, image)),
         {:ok, json} <-
           Jason.encode(%{"apiVersion" => "v1", "kind" => "List", "items" => items},
             maps: :strict
           ) do
      {:ok, json}
    else
      {:error, message} when is_binary(message) ->
        {:error, message}

      {:error, %{__exception__: true} = error} ->
        refused("cannot be written as JSON: #{Exception.message(error)}")

      {_items, 0} ->
        refused("names no image #{@placeholder}")
    end
  catch
    {:refused, message} -> refused(message)
  end

  defp refused(message), do: {:error, "#{@manifest} #{message}"}

  defp read(manifest) do
    case YamlElixir.read_all_from_string(manifest, merge_anchors: true) do
      {:ok, documents} -> documents |> Enum.reject(&(&1 in [nil, %{}])) |> objects()
      {:error, error} -> refused("is not valid YAML: #{Exception.message(error)}")
    end
  end

  defp objects(documents) do
    Enum.each(documents, &string_keys!/1)

    case Enum.reject(documents, &object?/1) do
      [] -> {:ok, documents}
      [other | _] -> refused("has a document that is not a Kubernetes object: #{inspect(other)}")
    end
  end

  defp object?(%{"apiVersion" => <<_, _::binary>>, "kind" => <<_, _::binary>>}), do: true
  defp object?(_document), do: false

  # JSON writes every key as a string, so a key that is not one could name a field no check saw.
  defp string_keys!(%{} = map) do
    Enum.each(map, fn
      {key, value} when is_binary(key) -> string_keys!(value)
      {key, _value} -> throw({:refused, "has a key that is not a string: #{inspect(key)}"})
    end)
  end

  defp string_keys!(list) when is_list(list), do: Enum.each(list, &string_keys!/1)
  defp string_keys!(_scalar), do: :ok

  # Walks a document, putting `image` in every container, and counting them.
  defp set_images(%{} = map, count, image) do
    {pairs, count} =
      Enum.map_reduce(map, count, fn
        {key, containers}, count when key in @container_lists ->
          {containers, count} = set_container_images(containers, count, image)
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

  defp set_container_images(containers, count, image) when is_list(containers) do
    Enum.map_reduce(containers, count, fn
      %{"image" => @placeholder} = container, count ->
        # Its other fields are walked too, so no container list hides inside one.
        set_images(%{container | "image" => image}, count + 1, image)

      %{} = container, _count ->
        throw(
          {:refused,
           "has a container whose image is #{inspect(container["image"])}, " <>
             "not #{@placeholder}: #{inspect(container["name"])}"}
        )

      other, _count ->
        throw({:refused, "has a container whose image is not given: #{inspect(other)}"})
    end)
  end

  # `initContainers:` with nothing after it, which Kubernetes reads as none.
  defp set_container_images(nil, count, _image), do: {nil, count}

  defp set_container_images(other, _count, _image),
    do: throw({:refused, "has containers that are not a list: #{inspect(other)}"})

  # `ehos-contract` is a private repository, so its packages are fetched here, with this
  # machine's Git credentials, and the image is built from them without reaching GitHub. When
  # they are already fetched at the locked commits, nothing is fetched (CI's `Cluster` job fetches
  # them in a step of its own, with a token that may read that repository only).
  defp fetch_dependencies(runner, progress) do
    progress.({:step, "Fetching ledger's dependencies (#{@source})"})

    case runner.run_in(Ehos.Dev.path(@source), "mix", ["deps.get", "--only", "prod"]) do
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
    progress.({:step, "Deploying ledger to #{@namespace}"})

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
    progress.({:step, "Waiting for ledger's database and for ledger"})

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
