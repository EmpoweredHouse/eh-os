defmodule Ehos.Dev.Doctor do
  @moduledoc """
  Checks that a machine is ready to develop EHOS.

  It answers the questions that nothing else answers clearly: is Docker running, and is every tool
  pinned in `.tool-versions` installed at exactly that version (D-27). Every failed check says how
  to fix it.
  """

  alias EhosPlatform.CommandRunnerImpl

  @typedoc "The outcome of one check, with a sentence a developer can act on."
  @type check :: {:ok | :error, name :: String.t(), message :: String.t()}

  # How each external tool reports its version, and how that report is recognised: the program,
  # its arguments, and what precedes the version. asdf's `opentofu` runs as `tofu`, and `nodejs` as
  # `node`.
  @version_commands %{
    "kubectl" => {"kubectl", ["version", "--client"], "Client Version: v"},
    "k3d" => {"k3d", ["version"], "k3d version v"},
    "helm" => {"helm", ["version", "--short"], "v"},
    "kubeconform" => {"kubeconform", ["-v"], "v"},
    "helm-docs" => {"helm-docs", ["--version"], "helm-docs version "},
    "opentofu" => {"tofu", ["version"], "OpenTofu v"},
    "nodejs" => {"node", ["--version"], "v"},
    "changie" => {"changie", ["--version"], "changie version v"}
  }

  @doc """
  Runs every check and returns their outcomes in a stable order.

  ## Options

    * `:runner` — the `EhosPlatform.CommandRunner` to use. Defaults to running real programs.
    * `:tool_versions` — the contents of `.tool-versions`. Defaults to reading the file from the
      eh-os checkout (`Ehos.Dev.root/0`).
    * `:runtime` — the Erlang/OTP and Elixir versions in use, as
      `%{erlang: String.t(), elixir: String.t()}`. Defaults to the running VM's.
  """
  @spec run(keyword()) :: [check()]
  # The checkout's own .tool-versions, at a path fixed here, unless a caller passes its contents.
  # sobelow_skip ["Traversal.FileModule"]
  def run(opts \\ []) do
    runner = Keyword.get(opts, :runner, CommandRunnerImpl)
    runtime = Keyword.get_lazy(opts, :runtime, &current_runtime/0)

    pinned =
      opts
      |> Keyword.get_lazy(:tool_versions, fn -> File.read!(Ehos.Dev.path(".tool-versions")) end)
      |> parse_tool_versions()

    [check_docker(runner) | Enum.map(pinned, &check_tool(&1, runner, runtime))]
  end

  @doc """
  Parses the contents of a `.tool-versions` file into `{tool, version}` pairs, in file order.

  Blank lines, comments and lines without a version are ignored.

      iex> Ehos.Dev.Doctor.parse_tool_versions("erlang 28.5\\n# pinned\\n\\nhelm 4.3.0\\n")
      [{"erlang", "28.5"}, {"helm", "4.3.0"}]
  """
  @spec parse_tool_versions(String.t()) :: [{String.t(), String.t()}]
  def parse_tool_versions(contents) do
    for line <- String.split(contents, "\n"),
        line = line |> String.split("#", parts: 2) |> hd() |> String.trim(),
        [tool, version | _] <- [String.split(line)] do
      {tool, version}
    end
  end

  defp check_docker(runner) do
    # `docker version` fails when the daemon does not answer; `docker info --format` exits 0.
    case runner.run("docker", ["version", "--format", "{{.Server.Version}}"]) do
      {version, 0} ->
        {:ok, "docker", "Docker #{String.trim(version)} is running"}

      {:error, :not_found} ->
        {:error, "docker",
         "Docker is not installed. Install Docker Desktop, OrbStack or Colima, then run this again"}

      {_output, _status} ->
        {:error, "docker", "Docker is installed but not running. Start it, then run this again"}
    end
  end

  defp check_tool({"erlang", pinned}, _runner, runtime) do
    compare("erlang", pinned, pinned, runtime.erlang)
  end

  defp check_tool({"elixir", pinned}, _runner, runtime) do
    # asdf pins Elixir as "1.20.5-otp-28"; the VM reports "1.20.5".
    [version | _] = String.split(pinned, "-otp-")
    compare("elixir", pinned, version, runtime.elixir)
  end

  defp check_tool({tool, pinned}, runner, _runtime) do
    case Map.fetch(@version_commands, tool) do
      {:ok, {program, args, prefix}} ->
        check_external(tool, pinned, runner.run(program, args), prefix)

      :error ->
        {:error, tool, "`#{tool}` is pinned in .tool-versions but the doctor cannot check it"}
    end
  end

  defp check_external(tool, pinned, {output, 0}, prefix) do
    # The pinned version must not be the start of a longer one: 1.36.4 is not 1.36.40.
    if output =~ ~r/#{Regex.escape(prefix <> pinned)}(?![\d.])/ do
      {:ok, tool, "#{tool} #{pinned}"}
    else
      {:error, tool,
       "#{tool} #{pinned} is pinned but another version runs. Run `asdf install` in this directory"}
    end
  end

  defp check_external(tool, pinned, {:error, :not_found}, _prefix) do
    {:error, tool, "#{tool} #{pinned} is not installed. Run `asdf install` in this directory"}
  end

  defp check_external(tool, pinned, {output, _status}, _prefix) do
    {:error, tool, "#{tool} #{pinned} did not report its version: #{String.trim(output)}"}
  end

  defp compare(tool, pinned, expected, actual) when expected == actual do
    {:ok, tool, "#{tool} #{pinned}"}
  end

  defp compare(tool, pinned, _expected, actual) do
    {:error, tool,
     "#{tool} #{pinned} is pinned but #{actual} runs. Run `asdf install` in this directory"}
  end

  # The path is built from the running VM's own root directory, never from input.
  # sobelow_skip ["Traversal.FileModule"]
  defp current_runtime do
    otp_release = to_string(:erlang.system_info(:otp_release))
    otp_version_file = Path.join([:code.root_dir(), "releases", otp_release, "OTP_VERSION"])

    %{erlang: otp_version_file |> File.read!() |> String.trim(), elixir: System.version()}
  end
end
