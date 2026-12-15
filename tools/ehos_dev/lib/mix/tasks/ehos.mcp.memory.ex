defmodule Mix.Tasks.Ehos.Mcp.Memory do
  @shortdoc "Measures the MCP server's memory in a built EHOS image"

  @moduledoc """
  Runs a built EHOS image as the MCP server (the `mcp` role) in Docker, and says how much memory
  it holds while it starts, once started, with its caches full at the chart's `maxViews` and
  `maxCredentials`, and at most while it answers real requests, 8 at once, each at the role's
  bounds (`Ehos.Dev.McpMemory`). The chart's `mcp.resources` are set from it (#2212, #2292).

      $ docker build -t ehos:measure .
      $ mix ehos.mcp.memory ehos:measure
      $ mix ehos.mcp.memory ehos:measure --cpus 8   # as on a node with 8 CPUs

  `--cpus` is the CPUs of the node measured for, 2 by default: the virtual machine starts a
  scheduler for each. It needs Docker with cgroup v2, as Docker Desktop and current Linux have it.
  It takes about two minutes. A run interrupted with Ctrl-C leaves its three containers running and
  their network, which `docker ps` and `docker network ls` show as `ehos-mcp-memory-…`; remove
  them with `docker rm -f` and `docker network rm`. It also leaves a directory of the same kind of
  name under the system's temporary directory.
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
      "Measuring #{image} as on a node with #{cpus} CPUs, in containers named #{McpMemory.container_prefix()}…"
    )

    case McpMemory.measure(image, [cpus: cpus] ++ opts) do
      {:ok, result} -> Mix.shell().info(report(result, cpus))
      {:error, reason} -> Mix.raise(reason)
    end
  end

  @spec usage() :: no_return()
  defp usage, do: Mix.raise("Usage: mix ehos.mcp.memory <image> [--cpus <count>]")

  defp report(
         %{
           start_peak: peak,
           started: started,
           full: full,
           loaded: loaded,
           high_water: high_water
         },
         cpus
       ) do
    %{views: views, credentials: credentials} = McpMemory.filled()

    %{requests: requests, waves: waves, body: body, view: view, answer: answer} =
      McpMemory.held()

    """
    The MCP server's anonymous memory, on a node with #{cpus} CPUs:
      while it starts: #{peak} MiB at most
      once started: #{started} MiB
      with #{views} views and #{credentials} credentials cached: #{full} MiB
      and while it answered #{requests * waves} requests, #{requests} at once, each with a #{kib(body)} KiB body, a #{kib(view)} KiB view and a #{kib(answer)} KiB answer: #{loaded} MiB at most of its samples
    The most memory of any kind its container held since it started, the fill and the page cache included: #{high_water} MiB\
    """
  end

  defp kib(bytes), do: div(bytes, 1_024)
end
