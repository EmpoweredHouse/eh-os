defmodule Ehos.Dev.Tofu do
  @moduledoc """
  Checks the OpenTofu modules under `deploy/tofu` (D-77) with OpenTofu's own tools:

    * `tofu fmt -check`, over every file, so the modules read the same whoever wrote them;
    * `tofu validate` in each root module, after `tofu init` without a backend and with the
      committed lock file read only, so a provider the lock file does not pin fails the check;
    * `tofu test` in each root module, which runs its `tests/*.tftest.hcl` against mock
      providers, so a variable's validation is tested with no cloud account.

  `tofu init` downloads the pinned providers once into `_build`, so a run needs the network only
  when a provider changes.
  """

  alias EhosPlatform.CommandRunnerImpl

  @typedoc "The outcome of one check, with a sentence a developer can act on."
  @type check :: {:ok | :error, name :: String.t(), message :: String.t()}

  @root "deploy/tofu"
  # Kept between runs, so `mix check` downloads a provider only when its pin changes.
  @plugin_cache "_build/tofu-plugin-cache"
  @data_dir "_build/tofu-check"

  @doc """
  Runs every check and returns their outcomes: formatting first, then each root module in name
  order.

  ## Options

    * `:runner` — the `EhosPlatform.CommandRunner` to use. Defaults to running real programs.
    * `:root` — the directory holding the modules. Defaults to `#{@root}`.
    * `:build` — where providers and OpenTofu's working files are kept. Defaults to `_build`.
  """
  @spec check(keyword()) :: [check()]
  # The build directory is the developer's own `_build`, or a test's temporary one.
  # sobelow_skip ["Traversal.FileModule"]
  def check(opts \\ []) do
    runner = Keyword.get(opts, :runner, CommandRunnerImpl)
    root = Keyword.get_lazy(opts, :root, fn -> Ehos.Dev.path(@root) end)
    build = Keyword.get_lazy(opts, :build, fn -> Ehos.Dev.path("_build") end)
    plugin_cache = Path.expand(Path.join(build, Path.basename(@plugin_cache)))
    File.mkdir_p!(plugin_cache)

    [fmt(runner, root) | Enum.map(root_modules(root), &validate(runner, &1, build, plugin_cache))]
  end

  @doc """
  The root modules under `root`: each directory holding a `versions.tf`, in name order.
  """
  @spec root_modules(Path.t()) :: [Path.t()]
  def root_modules(root) do
    root
    |> Path.join("*/versions.tf")
    |> Path.wildcard()
    |> Enum.map(&Path.dirname/1)
    |> Enum.sort()
  end

  defp fmt(runner, root) do
    case runner.run("tofu", ["fmt", "-check", "-recursive", "-diff", "-no-color", root]) do
      {_output, 0} ->
        {:ok, "tofu fmt", "#{root} is formatted"}

      {:error, :not_found} ->
        not_installed("tofu fmt")

      {output, _status} ->
        {:error, "tofu fmt", "run `tofu fmt -recursive #{root}`:\n" <> output}
    end
  end

  defp validate(runner, module, build, plugin_cache) do
    name = "tofu validate #{module}"

    env = [
      {"TF_DATA_DIR", Path.expand(Path.join([build, Path.basename(@data_dir), module]))},
      {"TF_PLUGIN_CACHE_DIR", plugin_cache},
      {"TF_IN_AUTOMATION", "1"}
    ]

    init = ["-chdir=#{module}", "init", "-backend=false", "-input=false", "-lockfile=readonly"]

    with {:init, {_output, 0}} <- {:init, runner.run_env("tofu", init ++ ["-no-color"], env)},
         {:validate, {_output, 0}} <-
           {:validate, runner.run_env("tofu", ["-chdir=#{module}", "validate", "-no-color"], env)},
         {:test, {_output, 0}} <-
           {:test, runner.run_env("tofu", ["-chdir=#{module}", "test", "-no-color"], env)} do
      {:ok, name, "#{module} is valid and its tests pass"}
    else
      {_step, {:error, :not_found}} ->
        not_installed(name)

      {step, {output, status}} ->
        {:error, name, "`tofu #{step}` exited with #{status}:\n" <> output}
    end
  end

  defp not_installed(name),
    do: {:error, name, "`tofu` is not installed. Run `asdf install` in this directory"}
end
