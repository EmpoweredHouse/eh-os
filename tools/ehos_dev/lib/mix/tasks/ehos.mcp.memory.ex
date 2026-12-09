defmodule Mix.Tasks.Ehos.Mcp.Memory do
  @shortdoc "Measures the MCP server's memory in a built EHOS image"

  @moduledoc """
  Runs a built EHOS image as the MCP server (the `mcp` role) in Docker, and says how much memory
  it holds while it starts, once started, with its caches full at the chart's `maxViews` and
  `maxCredentials`, and while it holds 8 requests at once (`Ehos.Dev.McpMemory`). The chart's `mcp.resources` are set from it (#2212).

      $ docker build -t ehos:measure .
      $ mix ehos.mcp.memory ehos:measure
      $ mix ehos.mcp.memory ehos:measure --cpus 8   # as on a node with 8 CPUs

  `--cpus` is the CPUs of the node measured for, 2 by default: the virtual machine starts a
  scheduler for each. It needs Docker with cgroup v2, as Docker Desktop and current Linux have it.
  It takes about a minute. A run interrupted with Ctrl-C leaves its container running, which
  `docker ps` shows as `ehos-mcp-memory-…`; remove it with `docker rm -f`. It also leaves a
  directory of the same kind of name under the system's temporary directory.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.McpMemory

  @impl Mix.Task
  def run(args), do: run(args, [])

  @doc """
  Runs the task with `opts`, which `Ehos.Dev.McpMemory.measure/2` takes: `:runner` and `:clock`,
  for tests.
  """
  @spec run([String.t()], keyword()) :: :ok
  def run(args, opts) do
    case OptionParser.parse(args, strict: [cpus: :integer]) do
      {parsed, [image], []} -> measure(image, Keyword.get(parsed, :cpus, 2), opts)
      _other -> usage()
    end
  end

  defp measure(_image, cpus, _opts) when cpus < 1, do: usage()

  defp measure(image, cpus, opts) do
    Mix.shell().info(
      "Measuring #{image} as on a node with #{cpus} CPUs, in a container named #{McpMemory.container_prefix()}…"
    )

    case McpMemory.measure(image, [cpus: cpus] ++ opts) do
      {:ok, result} -> Mix.shell().info(report(result, cpus))
      {:error, reason} -> Mix.raise(reason)
    end
  end

  @spec usage() :: no_return()
  defp usage, do: Mix.raise("Usage: mix ehos.mcp.memory <image> [--cpus <count>]")

  defp report(%{start_peak: peak, started: started, full: full, loaded: loaded}, cpus) do
    %{views: views, credentials: credentials} = McpMemory.filled()
    %{requests: requests, body: body, view: view, answer: answer} = McpMemory.held()

    """
    The MCP server's anonymous memory, on a node with #{cpus} CPUs:
      while it starts: #{peak} MiB at most
      once started: #{started} MiB
      with #{views} views and #{credentials} credentials cached: #{full} MiB
      and #{requests} requests held, each with a #{mib(body)} MiB body, a #{mib(view)} MiB view and a #{mib(answer)} MiB answer: #{loaded} MiB\
    """
  end

  defp mib(bytes), do: div(bytes, 1_048_576)
end
