defmodule Mix.Tasks.Ehos.Mcp.Memory do
  @shortdoc "Measures the MCP server's memory in a built EHOS image"

  @moduledoc """
  Runs a built EHOS image as the MCP server (the `mcp` role) in Docker, and says how much memory
  it holds while it starts, once started, and with its caches full at the chart's `maxViews` and
  `maxCredentials` (`Ehos.Dev.McpMemory`). The chart's `mcp.resources` are set from it (#2212).

      $ docker build -t ehos:measure .
      $ mix ehos.mcp.memory ehos:measure

  It needs Docker with cgroup v2, as Docker Desktop and current Linux have it.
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
  def run([image], opts) do
    case McpMemory.measure(image, opts) do
      {:ok, result} -> Mix.shell().info(report(result))
      {:error, reason} -> Mix.raise(reason)
    end
  end

  def run(_args, _opts), do: Mix.raise("Usage: mix ehos.mcp.memory <image>")

  defp report(%{start_peak: peak, started: started, full: full}) do
    %{views: views, credentials: credentials} = McpMemory.filled()

    """
    The MCP server's anonymous memory, with 2 CPUs:
      while it starts: #{peak} MiB at most
      once started: #{started} MiB
      with #{views} views and #{credentials} credentials cached: #{full} MiB\
    """
  end
end
