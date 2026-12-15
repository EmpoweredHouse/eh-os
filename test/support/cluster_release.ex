defmodule Ehos.ClusterRelease do
  @moduledoc """
  EHOS's Helm release in the test cluster, for the cluster tests of public certificates (D-158),
  which change it and put it back when they end: its revision and values, the chart rendered over
  them, an upgrade and a rollback.

  test/cluster/public_certificates_test.exs, mapped_domains_test.exs and move_test.exs share it
  (#1311). Nothing here prints a value of the release, which can hold a credential, unless helm
  itself fails.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import Ehos.ClusterCase, only: [cluster: 0, namespace: 0]
  import ExUnit.Assertions, only: [assert: 2, flunk: 1]

  alias Ehos.Dev.Cluster

  @chart "deploy/charts/ehos"

  @typedoc """
  What an upgrade or a rollback waits for: `:ready` waits for every object, custom resources
  included, as `--wait` does; `:workloads` for the workloads alone, as `--wait=legacy` does;
  `:none` for nothing, for an upgrade whose objects may not all become ready.
  """
  @type wait :: :ready | :workloads | :none

  @doc "The kube context of the test cluster."
  @spec context() :: String.t()
  def context, do: Cluster.context(cluster())

  @doc """
  Runs helm with `args` against the test cluster, in EHOS's namespace: its exit status and what it
  printed. stdout alone with `stderr: false`, where JSON is read and a warning of helm's on stderr
  would not parse; both otherwise.
  """
  @spec helm([String.t()], keyword()) :: {String.t(), non_neg_integer()}
  def helm(args, opts \\ []) do
    System.cmd("helm", ["--kube-context", context(), "-n", namespace() | args],
      stderr_to_stdout: Keyword.get(opts, :stderr, true)
    )
  end

  @doc "The release's revision, which a test that changes the release rolls it back to."
  @spec revision() :: pos_integer()
  def revision do
    {json, 0} = helm(["status", "ehos", "-o", "json"], stderr: false)
    json |> Jason.decode!() |> Map.fetch!("version")
  end

  @doc "The values the release was installed with."
  @spec values() :: map()
  def values do
    {json, 0} = helm(["get", "values", "ehos", "-o", "json"], stderr: false)
    Jason.decode!(json)
  end

  @doc """
  The chart as an upgrade with `values`, helm's flags, over the release's values, would install it,
  for the installer to take what it applies from; the release's values are written in `dir`.
  """
  @spec render!([String.t()], Path.t()) :: String.t()
  def render!(values, dir) do
    reused = Path.join(dir, "values-#{System.unique_integer([:positive])}.json")
    # The values can hold a credential, and `dir` may be readable by others: the file is the
    # owner's alone before anything is written to it.
    File.touch!(reused)
    File.chmod!(reused, 0o600)
    File.write!(reused, Jason.encode!(values()))

    {output, status} = helm(["template", "ehos", @chart, "-f", reused] ++ values)
    assert status == 0, "helm template exited #{status}:\n#{output}"
    output
  end

  @doc """
  Upgrades the release with `values`, helm's flags, over the values it has, waiting up to ten
  minutes for what `wait:` says (`:ready` by default).
  """
  @spec upgrade([String.t()], keyword()) :: :ok | {:error, String.t()}
  def upgrade(values, opts \\ []) do
    case helm_once_more(
           ["upgrade", "ehos", @chart, "--reuse-values"] ++
             wait(opts) ++ ["--timeout", "10m"] ++ values
         ) do
      {_output, 0} -> :ok
      {output, status} -> {:error, "helm upgrade exited #{status}:\n#{output}"}
    end
  end

  # #2461: helm with `args`, run once more, and saying so, when it failed on an admission webhook's
  # call whose connection was dropped or timed out: cert-manager's webhook answered the other
  # upgrades of the same run, and its pod had not restarted. A webhook that refuses the object
  # fails at once. When the second run fails too, both outputs are kept.
  defp helm_once_more(args) do
    args |> helm() |> once_more(args)
  end

  defp once_more({output, status} = failed, args) when status != 0 do
    if webhook_dropped?(output) do
      IO.puts(
        "helm #{hd(args)} met a webhook call whose connection was dropped; running it once more"
      )

      args |> helm() |> after_first(output)
    else
      failed
    end
  end

  defp once_more(done, _args), do: done

  defp after_first({_again, 0} = done, _first), do: done

  defp after_first({again, status}, first),
    do: {"#{first}\nThen, run once more:\n#{again}", status}

  @doc """
  Whether helm's output says an admission webhook's call failed because its connection was dropped
  or timed out, not because the webhook refused the object.
  """
  @spec webhook_dropped?(String.t()) :: boolean()
  def webhook_dropped?(output) do
    Regex.match?(
      ~r/failed calling webhook "[^"]+": failed to call webhook: Post "[^"]+": ((unexpected )?EOF|.*context deadline exceeded|.*Client\.Timeout exceeded|.*i\/o timeout|.*TLS handshake timeout|.*connection reset by peer|.*http2: client connection lost)/,
      output
    )
  end

  @doc "As `upgrade/2`, failing the test with helm's output when the upgrade fails."
  @spec upgrade!([String.t()], keyword()) :: :ok
  def upgrade!(values, opts \\ []) do
    case upgrade(values, opts) do
      :ok -> :ok
      {:error, message} -> flunk(message)
    end
  end

  @doc """
  Rolls the release back to `revision`, waiting up to ten minutes for what `wait:` says (`:ready` by
  default): a step of a test's restore, as `{what it printed, exit status}`.
  """
  @spec rollback(pos_integer(), keyword()) :: {String.t(), non_neg_integer()}
  def rollback(revision, opts \\ []) do
    helm_once_more(
      ["rollback", "ehos", to_string(revision)] ++ wait(opts) ++ ["--timeout", "10m"]
    )
  end

  defp wait(opts) do
    case Keyword.get(opts, :wait, :ready) do
      :ready -> ["--wait"]
      :workloads -> ["--wait=legacy"]
      :none -> []
    end
  end
end
