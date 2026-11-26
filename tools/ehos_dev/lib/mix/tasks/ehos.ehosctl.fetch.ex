defmodule Mix.Tasks.Ehos.Ehosctl.Fetch do
  @shortdoc "Downloads the ehosctl release eh-os pins into _build, checked by its SHA-256"

  @moduledoc """
  Puts the `ehosctl` release this repository pins (`Ehos.Dev.Ehosctl`) for this machine where the
  server check and the cluster tests run it from, `_build/ehosctl/<version>`, and prints its path.
  A binary already there whose SHA-256 is the pinned one is kept, with nothing asked of GitHub;
  otherwise it is downloaded and checked against the release's `SHA256SUMS` and the pinned
  SHA-256.

      $ mix ehos.ehosctl.fetch

  CI's Cluster job runs it once, before the cluster is made, over the copy its cache restored, so
  the tests download nothing.

  `EHOSCTL_RELEASE_TOKEN`, a GitHub token, is optional: EmpoweredHouse/ehos-tools is public, and
  the token only lifts GitHub's limit on requests without one.

  ## Options

    * `--dir` — another directory to keep it in, for tests.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.Ehosctl
  alias Ehos.Dev.EnvironmentImpl

  @impl Mix.Task
  def run(args), do: run(args, [])

  @doc """
  Runs the task with `args`, as `run/1` does.

  ## Options

    * `:environment` — the `Ehos.Dev.Environment` the token is read from. Defaults to
      `Ehos.Dev.EnvironmentImpl`; for tests.
    * `:req_options` — Req's options for the requests to GitHub; for tests.
  """
  @spec run([String.t()], keyword()) :: :ok
  def run(args, opts) do
    environment = Keyword.get(opts, :environment, EnvironmentImpl)
    {switches, _rest} = OptionParser.parse!(args, strict: [dir: :string])
    dir = switches |> Keyword.get(:dir, Ehosctl.dir()) |> Path.expand()

    case Ehosctl.binary(dir, environment.get("EHOSCTL_RELEASE_TOKEN"),
           req_options: Keyword.get(opts, :req_options, [])
         ) do
      {:ok, path} ->
        Mix.shell().info(path)

      {:error, message} ->
        Mix.raise(message)
    end
  end
end
