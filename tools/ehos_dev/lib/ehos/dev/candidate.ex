defmodule Ehos.Dev.Candidate do
  @moduledoc """
  Deploys an application as a candidate to an environment of the local cluster, through EHOS's
  API, from a bundle directory as `mix ehos_contract.bundle` writes it and the application's export
  document beside it (D-EI).

  `deploy/1` sends `POST /api/v1/deployments?environment=<name>&image=<image>` as
  `ehosctl deploy --bundle` sends it: the part `manifest`, a part `graph` for each graph document
  in the order `bundle.json` lists them, and `assistant` when the bundle has an assistant document.
  After them it sends `ei_export`, the export document, which no release of `ehosctl` sends yet.
  Each file of the bundle is checked against its size and SHA-256 in `bundle.json` first, and is
  read only at a path a version of `bundle.json` allows. An index of `ehos.bundle/v4` may name the
  export document itself.

  The request is the platform administrator's: a credential for EHOS's API that
  `test/support/cluster/candidate_credential.exs` issues in the governance pod
  (`Ehos.Dev.ServerCheck.governance_eval/4`), which nothing prints. EHOS answers at
  `https://ehos.localhost`, verified with the cluster's CA (D-45).
  """

  alias Ehos.Dev.Cluster
  alias Ehos.Dev.ServerCheck
  alias EhosPlatform.CommandRunnerImpl

  @script "test/support/cluster/candidate_credential.exs"
  @marker "CANDIDATE_CREDENTIAL"
  @versions ~w(ehos.bundle/v1 ehos.bundle/v2 ehos.bundle/v3 ehos.bundle/v4)
  # The paths each version of bundle.json allows, so that no path leads out of the bundle.
  @paths %{
    "manifest" => ~r/\Aehos\.manifest\.json\z/,
    "graph" => ~r/\Agraph\/[A-Za-z0-9][A-Za-z0-9._-]*\.json\z/,
    "assistant" => ~r/\Aehos\.assistant\.json\z/,
    "ei_export" => ~r/\Aei_export\.json\z/
  }

  @doc """
  Deploys the bundle in `:bundle`, a directory, with the export document in `:ei_export`, a file
  (optional), and the image `:image`, to the environment `:environment`.

  Other options: `:config`, `:runner` and `:progress`, as for `Ehos.Dev.Cluster.up/1`, and
  `:plug`, a `Req.Test` plug that answers in EHOS's place, for tests.
  """
  @spec deploy(keyword()) :: {:ok, String.t()} | {:error, String.t()}
  # The files read are those of the bundle directory the developer names, at the paths a version
  # of bundle.json allows, and the export document the developer names.
  # sobelow_skip ["Traversal.FileModule"]
  def deploy(opts) do
    cluster =
      opts
      |> Keyword.get_lazy(:config, fn -> File.read!(Cluster.config_file()) end)
      |> Cluster.parse_config()

    runner = Keyword.get(opts, :runner, CommandRunnerImpl)
    progress = Keyword.get(opts, :progress, fn _event -> :ok end)
    environment = Keyword.fetch!(opts, :environment)

    with {:ok, parts} <- parts(Keyword.fetch!(opts, :bundle), Keyword.get(opts, :ei_export)),
         {:ok, %{"token" => token}} <- credential(cluster, runner, progress),
         {:ok, response} <- post(cluster, token, parts, Keyword.put(opts, :progress, progress)) do
      answer(response, environment)
    end
  end

  @doc """
  The parts of the deployment, in the order they are sent, from the bundle directory `dir` and
  the export document `ei_export` (nil for none): each file of the bundle checked against its size
  and SHA-256 in `bundle.json`.
  """
  @spec parts(Path.t(), Path.t() | nil) :: {:ok, [{String.t(), binary()}]} | {:error, String.t()}
  # sobelow_skip ["Traversal.FileModule"]
  def parts(dir, ei_export) do
    with {:ok, index} <- index(dir),
         {:ok, manifest} <- bundled(dir, "manifest", index["manifest"]),
         {:ok, graph} <- graph(dir, index["graph"]),
         {:ok, assistant} <- optional(dir, "assistant", index["assistant"]),
         {:ok, export} <- export(dir, index["ei_export"], ei_export) do
      {:ok,
       [{"manifest", manifest}] ++
         Enum.map(graph, &{"graph", &1}) ++
         part("assistant", assistant) ++ part("ei_export", export)}
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp index(dir) do
    path = Path.join(dir, "bundle.json")

    with {:ok, bytes} <- read(path),
         {:ok, %{"schema" => version} = index} when version in @versions <- Jason.decode(bytes) do
      openapi(index)
    else
      {:error, message} when is_binary(message) -> {:error, message}
      _other -> {:error, "#{path} is not a bundle.json of #{Enum.join(@versions, ", ")}"}
    end
  end

  # A utility service's OpenAPI file goes with its build, which a candidate made from files has none.
  defp openapi(%{"openapi" => _file}),
    do: {:error, "bundle.json names an OpenAPI file: deploy a utility service with ehosctl"}

  defp openapi(index), do: {:ok, index}

  defp graph(dir, files) when is_list(files) do
    Enum.reduce_while(files, {:ok, []}, fn file, {:ok, read} ->
      case bundled(dir, "graph", file) do
        {:ok, bytes} -> {:cont, {:ok, read ++ [bytes]}}
        error -> {:halt, error}
      end
    end)
  end

  defp graph(_dir, _files), do: {:error, "bundle.json lists no graph documents"}

  defp optional(_dir, _name, nil), do: {:ok, nil}
  defp optional(dir, name, file), do: bundled(dir, name, file)

  defp export(_dir, nil, nil), do: {:ok, nil}
  defp export(dir, file, nil), do: bundled(dir, "ei_export", file)
  # sobelow_skip ["Traversal.FileModule"]
  defp export(_dir, nil, path), do: read(path)

  defp export(_dir, _file, _path),
    do: {:error, "bundle.json names an export document: leave out --ei-export"}

  # sobelow_skip ["Traversal.FileModule"]
  defp bundled(dir, name, %{"path" => path, "bytes" => bytes, "sha256" => sha256})
       when is_binary(path) do
    with :ok <- allowed(name, path),
         {:ok, read} <- read(Path.join(dir, path)) do
      if byte_size(read) == bytes and digest(read) == sha256,
        do: {:ok, read},
        else:
          {:error,
           "#{path} is not the file bundle.json names: it holds #{byte_size(read)} bytes, " <>
             "SHA-256 #{digest(read)}"}
    end
  end

  defp bundled(_dir, name, _file), do: {:error, "bundle.json names no file for #{name}"}

  defp allowed(name, path) do
    if Regex.match?(Map.fetch!(@paths, name), path),
      do: :ok,
      else: {:error, "bundle.json names #{inspect(path)} for #{name}, a path no version allows"}
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp read(path) do
    case File.read(path) do
      {:ok, bytes} -> {:ok, bytes}
      {:error, reason} -> {:error, "Cannot read #{path}: #{:file.format_error(reason)}"}
    end
  end

  defp digest(bytes), do: :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)

  defp part(_name, nil), do: []
  defp part(name, bytes), do: [{name, bytes}]

  defp credential(cluster, runner, progress) do
    progress.({:step, "Issuing a credential of the administrator in the governance pod"})
    kubectl = &runner.run("kubectl", ["--context", Cluster.context(cluster) | &1])
    ServerCheck.governance_eval(kubectl, @script, @marker, [])
  end

  defp post(cluster, token, parts, opts) do
    boundary = 16 |> :crypto.strong_rand_bytes() |> Base.encode16(case: :lower)

    query =
      URI.encode_query(
        environment: Keyword.fetch!(opts, :environment),
        image: Keyword.fetch!(opts, :image)
      )

    request =
      [
        method: :post,
        url: "https://127.0.0.1:#{cluster.https_port}/api/v1/deployments?" <> query,
        headers: [
          {"host", Cluster.host()},
          {"authorization", "Bearer " <> token},
          {"content-type", "multipart/form-data; boundary=" <> boundary}
        ],
        body: multipart(parts, boundary),
        connect_options: [
          hostname: Cluster.host(),
          transport_opts: [cacertfile: Cluster.ca_file()]
        ],
        retry: false,
        redirect: false,
        receive_timeout: 120_000
      ] ++ Keyword.take(opts, [:plug])

    opts[:progress].({:step, "Deploying the parts #{Enum.map_join(parts, ", ", &elem(&1, 0))}"})
    {:ok, _apps} = Application.ensure_all_started(:req)

    case Req.request(request) do
      {:ok, response} -> {:ok, response}
      {:error, error} -> {:error, "EHOS did not answer: #{Exception.message(error)}"}
    end
  end

  defp multipart(parts, boundary) do
    Enum.map_join(parts, fn {name, bytes} ->
      "--#{boundary}\r\ncontent-disposition: form-data; name=\"#{name}\"\r\n" <>
        "content-type: application/json\r\n\r\n" <> bytes <> "\r\n"
    end) <> "--#{boundary}--\r\n"
  end

  defp answer(%Req.Response{status: 201, body: %{"deployment" => id, "state" => state}}, to),
    do: {:ok, "Deployed the candidate to #{to}: deployment #{id}, #{state}"}

  defp answer(%Req.Response{status: status, body: %{} = body}, _to) do
    said = Enum.map_join(List.wrap(body["reasons"]), "", &("\n  " <> &1))

    {:error,
     "EHOS refused the deployment (#{status} #{body["error"]}): #{body["message"]}" <> said}
  end

  defp answer(%Req.Response{status: status}, _to),
    do: {:error, "EHOS answered #{status}, and not with JSON"}
end
