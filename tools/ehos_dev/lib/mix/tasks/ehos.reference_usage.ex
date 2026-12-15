defmodule Mix.Tasks.Ehos.ReferenceUsage do
  @shortdoc "Measures what a reference installation of EHOS uses, on a new k3d cluster"

  @moduledoc """
  Makes a new k3d cluster, `ehos-reference`, with one node pinned to 2 CPUs and capped in memory,
  installs EHOS on it from this checkout's chart with the chart's defaults, deploys ehos-ledger to
  production, runs a fixed scenario, and samples every pod's memory and CPU from its cgroup every 5
  seconds (`Ehos.Dev.ReferenceUsage`). Then it deletes the cluster, adds the run to
  `tools/ehos_dev/priv/reference_usage.json`, and prints a table.

      $ GHCR_USERNAME=… GHCR_TOKEN=… mix ehos.reference_usage
      $ mix ehos.reference_usage --memory 8g --steady 600
      $ mix ehos.reference_usage --new          # the first run of a new set

  The scenario: every page of the console and every tool of the MCP server once; 5 minutes of a
  small team's traffic; a production rollout of ledger with a migration; an upgrade of EHOS that
  starts every pod of its image again; 90 seconds of rest; and one more ephemeral environment.

  Options:

    * `--cpus` (2) and `--memory` (`6g`) — the node's CPUs and its memory;
    * `--steady` (300) — the seconds of traffic alone;
    * `--console-users` (3), `--dwell` (10) — the people in the console, and the seconds each
      stays on a page;
    * `--ledger-rps` (5) — requests to ledger each second;
    * `--sql-per-second` (1) — queries each second in the data session;
    * `--mcp-every` (5) — the seconds between two tool calls of the assistant;
    * `--new` — start the file again, rather than add a run to it;
    * `--output` — another file than the checkout's;
    * `--keep` — keep the cluster afterwards, for a look at it; delete it with
      `k3d cluster delete ehos-reference`.

  It needs port 443 on 127.0.0.1, which the local cluster of `mix ehos.cluster` takes: stop that
  one first with `k3d cluster stop ehos`, and start it again afterwards. It needs Docker with cgroup
  v2, and `GHCR_USERNAME` and `GHCR_TOKEN`, a classic token
  with `read:packages`, for ehos-ledger's private images. It takes about 40 minutes.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.Progress
  alias Ehos.Dev.ReferenceUsage
  alias Ehos.Dev.ReferenceUsage.Report

  @switches [
    cpus: :integer,
    memory: :string,
    steady: :integer,
    console_users: :integer,
    dwell: :integer,
    ledger_rps: :integer,
    sql_per_second: :integer,
    mcp_every: :integer,
    new: :boolean,
    output: :string,
    keep: :boolean
  ]

  @impl Mix.Task
  def run(args) do
    case OptionParser.parse(args, strict: @switches) do
      {parsed, [], []} -> measure(parsed)
      _other -> usage()
    end
  end

  # The people the setup makes: the operator and two more.
  @people 3

  defp measure(parsed) do
    cpus = Keyword.get(parsed, :cpus, 2)

    # A rate past 1 000 a second would leave a source no time to wait between two requests.
    if Enum.any?(parsed, fn {_name, value} -> is_integer(value) and value < 1 end) or
         Keyword.get(parsed, :console_users, @people) > @people or
         Enum.any?([:ledger_rps, :sql_per_second], &(Keyword.get(parsed, &1, 1) > 1000)),
       do: usage()

    # Only what the scenario sends with: eh-os's own application, which a task from eh-os's root
    # would start with `app.start`, is not measured here.
    for app <- [:req, :postgrex, :mint_web_socket],
        do: {:ok, _apps} = Application.ensure_all_started(app)

    result =
      ReferenceUsage.measure(
        cpus: cpus,
        memory: Keyword.get(parsed, :memory, "6g"),
        keep: Keyword.get(parsed, :keep, false),
        traffic: parsed,
        progress: &Progress.print/1
      )

    with {:ok, run} <- result,
         run = Map.put(run, "refused", wrong(run, cpus)),
         {:ok, written} <-
           ReferenceUsage.write(
             Keyword.get_lazy(parsed, :output, &ReferenceUsage.file/0),
             run,
             Keyword.get(parsed, :new, false)
           ) do
      Mix.shell().info(Report.table(written))
      checked(written, cpus)
    else
      {:error, reason} -> Mix.raise(reason)
    end
  end

  # Every pod must have seen the node's CPUs, or the run measured another server than it says; and
  # the traffic must have reached what it names (`Report.refused_sources/1`). What does not hold is
  # written in the run as `refused`, so a reader of the file sees it too.
  defp wrong(run, cpus) do
    other_cpus =
      for pod <- run["pods"],
          pod["allowed_cpus"] != [cpus],
          do: "#{pod["namespace"]}/#{pod["workload"]} was allowed other than #{cpus} CPUs"

    other_cpus ++ Report.refused_sources(run)
  end

  defp checked(%{"refused" => []} = run, cpus),
    do:
      Mix.shell().info(
        "\nRun #{run["number"]}: every pod was allowed #{cpus} CPUs, and the traffic ran."
      )

  defp checked(run, _cpus),
    do:
      Mix.raise(
        "Run #{run["number"]} is written, marked refused, since it does not hold:\n  " <>
          Enum.join(run["refused"], "\n  ")
      )

  @spec usage() :: no_return()
  defp usage do
    Mix.raise(
      "Usage: mix ehos.reference_usage [--cpus N] [--memory 6g] [--steady SECONDS] " <>
        "[--console-users 1-3] [--dwell SECONDS] [--ledger-rps N] [--sql-per-second N] " <>
        "[--mcp-every SECONDS] [--new] [--output FILE] [--keep]"
    )
  end
end
