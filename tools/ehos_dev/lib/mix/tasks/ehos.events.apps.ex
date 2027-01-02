defmodule Mix.Tasks.Ehos.Events.Apps do
  @shortdoc "Makes and builds the three applications of Stage 17's closing test"

  @moduledoc """
  Makes `events-a`, `events-b` and `events-c` with the `ehosctl init` eh-os pins, changes them as
  Stage 17's closing test needs, and leaves their images, as `docker save` writes them, and their
  manifests in a directory (`Ehos.Dev.EventsApps`).

      $ mix ehos.events.apps /tmp/events-apps

  It needs Docker with BuildKit, and runs every step that runs the projects' code inside a Docker
  build. CI runs it in the job "Events applications", and the closing test reads the directory
  from `EHOS_EVENTS_APPS`; without that variable, the test runs it itself.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.Ehosctl
  alias Ehos.Dev.EventsApps
  alias EhosPlatform.CommandRunnerImpl

  @impl Mix.Task
  def run(args), do: run(args, [])

  @doc """
  Runs the task with `opts`:

    * `:runner` — the `EhosPlatform.CommandRunner` that runs `docker`;
    * `:plug` — a `Req.Test` plug that answers in GitHub's place; for tests.
  """
  @spec run([String.t()], keyword()) :: :ok
  def run([dir], opts) do
    dir = Path.expand(dir)
    runner = Keyword.get(opts, :runner, CommandRunnerImpl)

    with {:ok, arch} <- docker_arch(runner),
         {:ok, ehosctl} <-
           Ehosctl.binary(
             Path.join(Ehosctl.dir(), "linux_" <> arch),
             [asset: "ehosctl_linux_" <> arch] ++ Keyword.take(opts, [:plug])
           ),
         :ok <- EventsApps.make(dir, ehosctl, toolchain(), runner: runner) do
      Mix.shell().info("The three applications are in #{dir}")
    else
      {:error, reason} -> Mix.raise(reason)
    end
  end

  def run(_args, _opts), do: Mix.raise("Usage: mix ehos.events.apps <directory>")

  # The `ehosctl` built for the machine Docker's builds run on, whatever runs this.
  defp docker_arch(runner) do
    case runner.run("docker", ["info", "--format", "{{.Architecture}}"]) do
      {output, 0} -> arch(String.trim(output))
      {:error, :not_found} -> {:error, "`docker` is not installed"}
      {output, status} -> {:error, "docker info failed with exit status #{status}:\n#{output}"}
    end
  end

  defp arch(architecture) when architecture in ["x86_64", "amd64"], do: {:ok, "x64"}
  defp arch(architecture) when architecture in ["aarch64", "arm64"], do: {:ok, "arm64"}
  defp arch(other), do: {:error, "ehosctl is not released for Linux on #{other}"}

  # eh-os's Erlang and Elixir, which the images that make the applications run.
  defp toolchain do
    pins =
      for line <- File.stream!(Ehos.Dev.path(".tool-versions")),
          [tool, version] <- [String.split(line)],
          into: %{},
          do: {tool, version}

    {Map.fetch!(pins, "erlang"), Map.fetch!(pins, "elixir")}
  end
end
