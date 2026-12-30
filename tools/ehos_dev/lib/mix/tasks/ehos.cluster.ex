defmodule Mix.Tasks.Ehos.Cluster do
  @shortdoc "Runs EHOS on a local Kubernetes cluster"

  @moduledoc """
  Runs EHOS on a local k3d cluster, installed from its distribution chart.

      $ mix ehos.cluster up       # create the cluster, install CloudNativePG and cert-manager, then deploy
      $ mix ehos.cluster up --from-release newest   # the same, installing that EHOS release first
      $ mix ehos.cluster up --k3s v1.36.4-k3s1      # the same, on that k3s instead of the pinned one
      $ mix ehos.cluster deploy   # build the image and install or upgrade EHOS with it
      $ mix ehos.cluster status   # EHOS's pods
      $ mix ehos.cluster start    # start a stopped cluster again, and mend what k3d's start broke
      $ mix ehos.cluster down     # delete the cluster and its registry, once you confirm
      $ mix ehos.cluster down --yes   # the same, without asking, as CI does
      $ mix ehos.cluster ledger   # build and deploy test/apps/ledger beside EHOS
      $ mix ehos.cluster outside-database   # a PostgreSQL beside the cluster, listed as a database outside it

  When `up` or `deploy` finishes, EHOS answers on https://ehos.localhost, with a certificate
  signed by the cluster's own CA, whose certificate is in `_build/k3d/ca.crt` (D-45). The cluster
  is ehos_platform's, `EhosPlatform.K3d.Cluster.ehos/1`, with every port on 127.0.0.1 (D-268); its
  k3d configuration is written to `_build/k3d/ehos.yaml`. See `Ehos.Dev.Cluster` for what each
  command does, and
  `Ehos.Dev.Ledger` for `ledger`, and `Ehos.Dev.OutsideDatabase` for `outside-database`.

  `--from-release` (`newest` or a version from `0.17.0` on, such as `0.18.0`) installs that EHOS release, from GHCR by
  digest, into the new cluster before the build, so the build's deploy is an upgrade and its
  migrations run over the release's data (D-92). The release is read with `EHOS_RELEASE_TOKEN`,
  else `GITHUB_TOKEN`, else `gh auth token`, which must read EmpoweredHouse/eh-os; it is pulled with
  `GHCR_USERNAME` and `GHCR_TOKEN`, a classic token with `read:packages` alone, since it becomes the
  pull credential every environment is given. In CI, all are the job's own token.

  `--k3s` (a k3s as rancher/k3s tags it, such as `v1.36.4-k3s1`) makes a new cluster on that k3s
  instead of the one ehos_platform pins, as CI's Cluster job does for the oldest Kubernetes a release
  names (D-268). A cluster that exists keeps its own k3s, and the other commands refuse one older
  than the pin (D-148).

  `down` says what would be lost, EHOS's data and every application deployed there with its data,
  and deletes only when you answer `y`. `--yes` deletes without asking; without it, and with nothing
  to answer from, as in CI, the cluster is kept and the task fails.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.Cluster
  alias Ehos.Dev.Ledger
  alias Ehos.Dev.OutsideDatabase
  alias Ehos.Dev.Progress
  alias EhosPlatform.K3d.Definition

  @commands %{
    "up" => {Cluster, :up},
    "deploy" => {Cluster, :deploy},
    "down" => {Cluster, :down},
    "status" => {Cluster, :status},
    "start" => {Cluster, :start},
    "ledger" => {Ledger, :deploy},
    "outside-database" => {OutsideDatabase, :start}
  }

  @impl Mix.Task
  def run(args) do
    {options, args} = OptionParser.parse!(args, strict: switches())

    {{module, command}, options} = command(args, options)
    progress = &Progress.print/1

    outcome(apply(module, command, [[progress: progress] ++ options]))
  end

  # The switches the task takes. Public for its test.
  @doc false
  @spec switches() :: keyword()
  def switches, do: [from_release: :string, k3s: :string, yes: :boolean]

  # A failed program's error is an `EhosPlatform.Failure`, which `Mix.raise/1` takes as its text.
  # Public for its test.
  @doc false
  @spec outcome({:ok, String.t()} | {:error, EhosPlatform.Failure.message()}) :: :ok
  def outcome({:ok, message}), do: Mix.shell().info(message)
  def outcome({:error, message}), do: Mix.raise(to_string(message))

  # --from-release and --k3s are up's alone, --yes down's alone. Public for its test.
  @doc false
  @spec command([String.t()], keyword()) :: {{module(), atom()}, keyword()}
  def command(["up"], options) do
    if Keyword.has_key?(options, :yes), do: usage()
    if not k3s?(Keyword.get(options, :k3s, "v0.0.0-k3s0")), do: usage()
    {Map.fetch!(@commands, "up"), options}
  end

  def command(["down"], yes: true),
    do: {Map.fetch!(@commands, "down"), [confirm: fn _ -> true end]}

  def command(["down"], options) when options in [[], [yes: false]],
    do: {Map.fetch!(@commands, "down"), [confirm: &confirm/1]}

  def command([name], []) when is_map_key(@commands, name), do: {Map.fetch!(@commands, name), []}
  def command(_args, _options), do: usage()

  # A k3s as rancher/k3s tags it, as EhosPlatform.K3d.Cluster takes it, whose Kubernetes is a
  # version: `K3d.check/2` compares it, and `Version` refuses a leading zero as in v01.37.1-k3s1.
  defp k3s?(k3s),
    do: k3s =~ ~r/\Av\d+\.\d+\.\d+-k3s\d+\z/ and match?({:ok, _}, Definition.kubernetes(k3s))

  @spec usage() :: no_return()
  defp usage do
    Mix.raise(
      "Usage: mix ehos.cluster up [--from-release newest|VERSION] [--k3s vX.Y.Z-k3sN] | " <>
        "deploy | status | " <>
        "start | down [--yes] | ledger | outside-database"
    )
  end

  # Enter, or nothing to read from, keeps the cluster.
  defp confirm(consequences), do: Mix.shell().yes?(consequences <> " Delete it?", default: :no)
end
