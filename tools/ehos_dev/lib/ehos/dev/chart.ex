defmodule Ehos.Dev.Chart do
  @moduledoc """
  Checks the distribution chart in `deploy/charts/ehos` with the standard Helm tools (D-27):

    * `helm lint`, strictly;
    * `helm unittest`, the chart's own tests in `tests/`;
    * `kubeconform`, which validates every rendered object against the schemas of the pinned
      Kubernetes version, and other operators' kinds against the CRDs catalog. It has no schema
      for `CustomResourceDefinition` objects, so those are skipped here; the API server validates
      them when the chart is installed;
    * `helm-docs`, whose generated `README.md` must match the committed one;
    * the usage check, `Ehos.Dev.Chart.Usage`: every pod of the chart, with every feature on, and
      every pod the operator makes, requests what the reference installation measurably uses
      (D-241).

  helm-unittest is a Helm plugin, which asdf cannot pin, so its version is pinned here and
  `setup/1` installs it.
  """

  alias Ehos.Dev.Chart.Operator
  alias Ehos.Dev.Chart.Usage
  alias Ehos.Dev.ReferenceUsage
  alias EhosPlatform.CommandRunnerImpl
  alias EhosPlatform.TmpDir

  @typedoc "The outcome of one check, with a sentence a developer can act on."
  @type check :: {:ok | :error, name :: String.t(), message :: String.t()}

  @chart "deploy/charts/ehos"
  # kubeconform downloads schemas on demand; kept here, a run needs the network only for new ones.
  @schema_cache "_build/kubeconform-cache"
  @kubernetes_version "1.37.1"
  @unittest_source "https://github.com/helm-unittest/helm-unittest"
  @unittest_version "1.1.2"

  # The chart refuses to render without these; any valid value will do outside a cluster.
  @digest "sha256:" <> String.duplicate("0", 64)
  @render_args [
    "--namespace",
    "ehos-system",
    "--set",
    "image.digest=" <> @digest,
    "--set",
    "governance.host=ehos.example.com"
  ]

  # The usage check renders every pod the reference installation runs: the data gateway, its relay
  # and the MCP server run only where the console's TLS and the applications' end in the cluster.
  @usage_args @render_args ++
                [
                  "--set",
                  "governance.ingress.tls.secretName=ehos-governance-tls",
                  "--set",
                  "environments.ingress.tls=true"
                ]

  # Kubernetes' own schemas, then the community catalog for other operators' kinds (the
  # CloudNativePG Cluster), pinned to one commit so validation does not change under us.
  @crds_catalog "https://raw.githubusercontent.com/datreeio/CRDs-catalog/ad3b08c5045129d7bb1eeffd8e61719b2c8dd1e2"

  @doc """
  Runs every check and returns their outcomes in a stable order.

  A check that needs a tool which is missing fails with how to install it; the other checks still
  run.

  ## Options

    * `:runner` — the `EhosPlatform.CommandRunner` to use. Defaults to running real programs.
    * `:chart` — the chart directory. Defaults to `#{@chart}`.
    * `:schema_cache` — where kubeconform keeps the schemas it downloads. Defaults to
      `#{@schema_cache}`.
    * `:reference` — the reference usage file. Defaults to `Ehos.Dev.ReferenceUsage.file/0`.
    * `:operator` — the operator's pods, as `Ehos.Dev.Chart.Operator.pods/0` gives them, which is
      the default.
    * `:others` — the requests of the pods beside the chart. Defaults to
      `Ehos.Dev.Chart.Usage.others/0`.
  """
  @spec check(keyword()) :: [check()]
  def check(opts \\ []) do
    runner = Keyword.get(opts, :runner, CommandRunnerImpl)
    chart = Keyword.get_lazy(opts, :chart, fn -> Ehos.Dev.path(@chart) end)
    schema_cache = Keyword.get_lazy(opts, :schema_cache, fn -> Ehos.Dev.path(@schema_cache) end)

    [
      lint(runner, chart),
      unittest(runner, chart),
      validate(runner, chart, schema_cache),
      docs(runner, chart),
      usage(runner, chart, opts)
    ]
  end

  @doc """
  Installs the pinned helm-unittest plugin, replacing any other version of it.

  Returns `{:ok, message}` or `{:error, message}`. Same options as `check/1`.
  """
  @spec setup(keyword()) :: {:ok | :error, String.t()}
  def setup(opts \\ []) do
    runner = Keyword.get(opts, :runner, CommandRunnerImpl)

    case unittest_plugin(runner) do
      :pinned ->
        {:ok, "helm-unittest #{@unittest_version} is installed"}

      :missing ->
        install_unittest(runner)

      {:other, version} ->
        replace_unittest(runner, version)

      {:error, message} ->
        {:error, message}
    end
  end

  defp replace_unittest(runner, version) do
    case runner.run("helm", ["plugin", "uninstall", "unittest"]) do
      {_output, 0} ->
        install_unittest(runner)

      {output, _status} ->
        {:error, "uninstalling helm-unittest #{version} failed:\n" <> output}
    end
  end

  defp install_unittest(runner) do
    # The plugin is not signed, which Helm 4 refuses unless told otherwise; the version is pinned.
    args = [
      "plugin",
      "install",
      @unittest_source,
      "--version",
      "v" <> @unittest_version,
      "--verify=false"
    ]

    case runner.run("helm", args) do
      {_output, 0} -> {:ok, "installed helm-unittest #{@unittest_version}"}
      {:error, :not_found} -> {:error, missing("helm")}
      {output, _status} -> {:error, "installing helm-unittest failed:\n" <> output}
    end
  end

  defp lint(runner, chart) do
    runner.run("helm", ["lint", chart, "--strict" | @render_args])
    |> outcome("lint", "helm", "helm lint passes")
  end

  defp unittest(runner, chart) do
    case unittest_plugin(runner) do
      :pinned ->
        runner.run("helm", ["unittest", chart])
        |> outcome("unittest", "helm", "the chart's tests pass")

      {:error, message} ->
        {:error, "unittest", message}

      _missing_or_other ->
        {:error, "unittest",
         "helm-unittest #{@unittest_version} is not installed. Run `mix ehos.chart.setup`"}
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp validate(runner, chart, schema_cache) do
    File.mkdir_p!(schema_cache)

    TmpDir.with_tmp_dir("ehos-chart", fn dir ->
      case runner.run("helm", ["template", "ehos", chart, "--output-dir", dir | @render_args]) do
        {_output, 0} ->
          runner.run("kubeconform", [
            "-strict",
            "-summary",
            "-kubernetes-version",
            @kubernetes_version,
            "-schema-location",
            "default",
            "-schema-location",
            @crds_catalog <> "/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json",
            "-skip",
            "CustomResourceDefinition",
            "-cache",
            schema_cache,
            dir
          ])
          |> outcome(
            "kubeconform",
            "kubeconform",
            "every object is valid for Kubernetes #{@kubernetes_version}"
          )

        result ->
          outcome(result, "kubeconform", "helm", "")
      end
    end)
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp usage(runner, chart, opts) do
    reference = Keyword.get_lazy(opts, :reference, &ReferenceUsage.file/0)
    others = Keyword.get_lazy(opts, :others, &Usage.others/0)

    with {:ok, operator} <- Keyword.get_lazy(opts, :operator, &Operator.pods/0),
         {:ok, documents} <- rendered(runner, chart),
         {:ok, file} <- reference_file(reference),
         {:ok, measured} <- Usage.derive(file),
         {:ok, message} <-
           Usage.check(measured, Usage.pods(documents, @digest) ++ operator, others) do
      {:ok, "usage", message}
    else
      {:error, [_ | _] = refusals} -> {:error, "usage", Enum.join(refusals, "\n")}
      {:error, message} -> {:error, "usage", message}
    end
  end

  defp rendered(runner, chart) do
    case runner.run("helm", ["template", "ehos", chart | @usage_args]) do
      {output, 0} -> {:ok, output |> YamlElixir.read_all_from_string!() |> Enum.filter(&is_map/1)}
      result -> {:error, elem(outcome(result, "usage", "helm", ""), 2)}
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp reference_file(path) do
    with {:ok, text} <- File.read(path),
         {:ok, %{} = file} <- Jason.decode(text) do
      {:ok, file}
    else
      _unread -> {:error, "#{path} cannot be read as the reference usage file"}
    end
  end

  # The paths are the chart directory in this repository and a fresh temporary directory, never
  # input from a request; this module runs only in `mix ehos.chart.*`.
  # sobelow_skip ["Traversal.FileModule"]
  defp docs(runner, chart) do
    # helm-docs writes in place, so it runs on a copy and the copy's README is compared.
    TmpDir.with_tmp_dir("ehos-chart", fn dir ->
      copy = Path.join(dir, "ehos")
      _copied = File.cp_r!(chart, copy)

      case runner.run("helm-docs", ["--chart-search-root", copy]) do
        {_output, 0} -> compare_readme(chart, copy)
        result -> outcome(result, "docs", "helm-docs", "")
      end
    end)
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp compare_readme(chart, copy) do
    if File.read(Path.join(copy, "README.md")) == File.read(Path.join(chart, "README.md")) do
      {:ok, "docs", "README.md matches values.yaml"}
    else
      {:error, "docs",
       "#{chart}/README.md is out of date. Run `helm-docs --chart-search-root #{chart}` and commit it"}
    end
  end

  defp unittest_plugin(runner) do
    case runner.run("helm", ["plugin", "list"]) do
      {output, 0} ->
        listed_unittest(output)

      {:error, :not_found} ->
        {:error, missing("helm")}

      {output, _status} ->
        {:error, "`helm plugin list` failed:\n" <> output}
    end
  end

  defp listed_unittest(output) do
    case Regex.run(~r/^unittest\s+(\S+)/m, output, capture: :all_but_first) do
      [@unittest_version] -> :pinned
      [version] -> {:other, version}
      nil -> :missing
    end
  end

  # The outcome of the check `name`, which ran `tool`.
  defp outcome({_output, 0}, name, _tool, message), do: {:ok, name, message}
  defp outcome({:error, :not_found}, name, tool, _message), do: {:error, name, missing(tool)}

  defp outcome({output, _status}, name, tool, _message),
    do: {:error, name, "`#{tool}` failed:\n" <> output}

  defp missing(tool), do: "`#{tool}` is not installed. Run `asdf install` in this directory"
end
