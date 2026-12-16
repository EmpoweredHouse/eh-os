defmodule Mix.Tasks.Ehos.Server.Check do
  @shortdoc "Makes a server from nothing with ehosctl, installs a release of EHOS and checks it"

  @moduledoc """
  Checks a server made from nothing, without a person (D-85), as the
  installation administrator does them (D-109), with the server's and the cluster's own access,
  which also reaches the console's functions as the platform's administrator. They run the released
  `ehosctl` this repository pins (`Ehos.Dev.Ehosctl`) and a released EHOS, by version.
  `ehosctl doctor`, the server, the tunnel and its state, EHOS installed, the provider's firewall
  from outside, `ehos-ledger` deployed
  through the console's functions, the governance plane down, G-23 measured and a restart, each
  step timed; with `--upgrade-to`, the upgrade to a later release too, ledger still serving, and a
  downgrade refused. See
  `Ehos.Dev.ServerCheck`. CI's Server check workflow runs it; it runs from a workstation too.

      $ mix ehos.server.check --version 0.17.0 --provider oci --upgrade-to 0.18.0  # make and check
      $ mix ehos.server.check down --version 0.17.0                                # remove it

  The server stays after the checks, whatever they found, until `down`, which asks nothing,
  removes the installation's folder, `~/.ehos/<name>`, once the server is removed, and succeeds when nothing was
  made: run it after every check.

  Nothing is asked and nothing read from a keychain. It needs, in its environment:

    * `GITHUB_TOKEN`, a GitHub token that reads eh-os's releases, which `ehosctl` reads its
      releases with;
    * `EHOS_STATE_PASSPHRASE`, which encrypts OpenTofu's state;
    * `GHCR_TOKEN`, a token that reads both EHOS's and ehos-ledger's packages, and
      `GHCR_USERNAME`, its user;
    * the provider's credentials: on Oracle, `~/.oci/config`, or `OCI_TENANCY_OCID`,
      `OCI_USER_OCID`, `OCI_FINGERPRINT`, `OCI_REGION` and `OCI_PRIVATE_KEY`, from which it is
      written (`Ehos.Dev.ServerCheck.oci_credentials/1`) only for a run or a `down` on Oracle
      (`Ehos.Dev.ServerCheck.oracle?/2`); on AWS and GCP, as `ehosctl server` reads them;
    * mise, which `ehosctl` runs OpenTofu, Helm and kubectl through, at the versions it pins.

  In a GitHub Actions job (`GITHUB_ACTIONS` is `true`), it reads the pull credential the cluster
  holds once EHOS is installed, and masks it in the job's log.

  ## Options

    * `--version` — the EHOS release to install, `0.17.0` or later: it must be a release, which is checked
      before anything is made, and is named, not `newest`, since `down` is given it too.
    * `--upgrade-to` — a later release to upgrade it to after the checks.
    * With `down`, `--version` is the release the check made the server from, whose modules
      remove it when an `up` cut off before it kept them; without it, the ones kept.
    * `--name` — the installation, `#{Ehos.Dev.ServerCheck.default_name()}` unless given.
    * `--ssh-key` — the key to log in with, `~/.ssh/ehos_<name>` unless given; made when missing.
    * `--summary` — a file the run's Markdown summary is appended to. Unless given,
      `GITHUB_STEP_SUMMARY` when set, as in a GitHub Actions job.
    * `--provider` — the cloud the server is made in, `oci`, `aws` or `gcp`: required for a run,
      since `ehosctl server up` chooses none.
    * `--region`, `--aws-profile`, `--gcp-project`, `--availability-domain` — as for
      `ehosctl server up`. SSH admits the machine that runs the check, which the first `up` finds.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.Ehosctl
  alias Ehos.Dev.EnvironmentImpl
  alias Ehos.Dev.Progress
  alias Ehos.Dev.Release
  alias Ehos.Dev.ServerCheck

  @switches [
    version: :string,
    upgrade_to: :string,
    name: :string,
    provider: :string,
    region: :string,
    aws_profile: :string,
    gcp_project: :string,
    ssh_key: :string,
    availability_domain: :integer,
    summary: :string
  ]

  @usage "Usage: mix ehos.server.check --version V --provider oci|aws|gcp [--upgrade-to W] | " <>
           "mix ehos.server.check down"

  @impl Mix.Task
  def run(args), do: run(args, [])

  @doc """
  Runs the task with `args`, as `run/1` does.

  ## Options

    * `:environment` — the `Ehos.Dev.Environment` the tokens, the state's passphrase, Oracle's
      credentials and `GITHUB_STEP_SUMMARY` are read from. Defaults to
      `Ehos.Dev.EnvironmentImpl`; for tests.
  """
  @spec run([String.t()], keyword()) :: :ok
  def run(args, run_opts) do
    environment = Keyword.get(run_opts, :environment, EnvironmentImpl)
    {options, commands} = OptionParser.parse!(args, strict: @switches)
    progress = &Progress.print/1
    name = Keyword.get(options, :name, ServerCheck.default_name())

    opts =
      options
      |> Keyword.take([
        :version,
        :upgrade_to,
        :provider,
        :region,
        :aws_profile,
        :gcp_project,
        :availability_domain
      ])
      |> Keyword.merge(name: name, progress: progress, env: &environment.get/1)

    result =
      with :ok <- check_command(commands, opts),
           :ok <- oci_credentials(commands, opts, environment),
           do: command(commands, options, opts, environment)

    outcome(result)
  end

  # In a GitHub Actions job, given `GITHUB_ACTIONS`, what the cluster holds as its pull credential
  # joins the log's mask (#2568), as the Cluster job's own step does for its cluster. Public for
  # its test.
  @doc false
  @spec mask(String.t() | nil) :: (String.t() -> :ok) | nil
  def mask("true"), do: &add_mask/1
  def mask(_elsewhere), do: nil

  defp add_mask(value), do: Mix.shell().info("::add-mask::" <> value)

  # A failed program's error is an `EhosPlatform.Failure`, which `Mix.raise/1` takes as its text.
  # Public for its test.
  @doc false
  @spec outcome(:ok | {:error, EhosPlatform.Failure.message()}) :: :ok
  def outcome(:ok), do: :ok
  def outcome({:error, message}), do: Mix.raise(to_string(message))

  # What can be refused without the network or a binary is refused first.
  defp check_command(["down"], _opts), do: :ok

  # The provider is checked here, not left to `ehosctl`: the pinned release may predate
  # ehos-tools#343 and still choose Oracle for a run that names none, or an empty one.
  # The version too: one the pinned ehosctl would refuse to install is refused before Oracle's
  # key is written or anything is downloaded, read or made.
  defp check_command([], opts) do
    if opts[:version] && opts[:provider] in ServerCheck.providers(),
      do: named(opts[:version]),
      else: Mix.raise(@usage)
  end

  defp check_command(_other, _opts), do: Mix.raise(@usage)

  # Oracle's key is written only for what acts on Oracle (#740).
  defp oci_credentials(commands, opts, environment) do
    command = if commands == ["down"], do: :down, else: :run

    if ServerCheck.oracle?(command, opts),
      do: ServerCheck.oci_credentials(env: &environment.get/1),
      else: :ok
  end

  # The pinned release's binary, in this checkout's `_build`, checked by its SHA-256: the one
  # there already, as after a check on this machine, or downloaded.
  defp ehosctl, do: Ehosctl.binary(Ehosctl.dir())

  # The binary only when a server was made, so `down` after a run that made nothing downloads
  # nothing.
  defp command(["down"], _options, opts, _environment) do
    binary = fn -> ehosctl() end

    with {:ok, message} <- ServerCheck.down(Keyword.put(opts, :binary, binary)),
         do: Mix.shell().info(message)
  end

  defp command([], options, opts, environment) do
    key = Keyword.get(options, :ssh_key, "~/.ssh/ehos_#{opts[:name]}")
    token = environment.get("GITHUB_TOKEN") || ""

    with :ok <- given(token),
         {:ok, binary} <- ehosctl(),
         {:ok, opts} <- releases(opts, token),
         {:ok, key} <- ServerCheck.ssh_key(key) do
      mask = mask(environment.get("GITHUB_ACTIONS"))

      {outcome, steps} =
        ServerCheck.run(Keyword.merge(opts, ssh_key: key, binary: binary, mask: mask))

      summary = ServerCheck.summary(steps, Keyword.take(opts, [:version, :upgrade_to, :provider]))
      Mix.shell().info(summary)
      write_summary(options[:summary] || environment.get("GITHUB_STEP_SUMMARY"), summary)
      check_result(outcome, steps)
    end
  end

  defp check_result(:ok, _steps), do: :ok

  defp check_result(:error, steps) do
    failed = Enum.find(steps, &(&1.outcome == :failed))
    {:error, "#{failed.title} failed:\n#{failed.detail}"}
  end

  # Each version named is a release of EHOS that names an image and a chart, read before a
  # server is made, which a version refused only at the install would waste; and the upgrade goes
  # up. The version is named, never `newest`, so `down` is given the same one the check made the
  # server from; `--upgrade-to newest` is resolved here.
  defp releases(opts, token) do
    with {:ok, from} <- release(opts[:version], "--version", token),
         {:ok, to} <- upgrade_release(from, opts[:upgrade_to], token) do
      {:ok, Keyword.merge(opts, version: from.version, upgrade_to: to)}
    end
  end

  # A version, and one the pinned ehosctl installs: its Traefik serves no EHOS before 0.17.0
  # (#846).
  defp named(version) do
    if match?({:ok, _}, Version.parse(version)),
      do: EhosPlatform.Install.traefik_serves(%{"version" => version}),
      else: {:error, "--version takes the version of a release, such as 0.18.0"}
  end

  defp given(""), do: {:error, "Set GITHUB_TOKEN to a token that reads EmpoweredHouse/eh-os"}
  defp given(_token), do: :ok

  defp release(version, option, token) do
    case Release.find(version, token) do
      {:ok, release} -> {:ok, release}
      {:error, :not_a_version} -> {:error, "#{option} takes a version, such as 0.18.0, or newest"}
      {:error, message} -> {:error, message}
    end
  end

  defp upgrade_release(_from, nil, _token), do: {:ok, nil}

  defp upgrade_release(from, to, token) do
    with {:ok, to} <- release(to, "--upgrade-to", token) do
      if Version.compare(to.version, from.version) == :gt,
        do: {:ok, to.version},
        else: {:error, "--upgrade-to #{to.version} is not later than --version #{from.version}"}
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp write_summary(nil, _summary), do: :ok
  defp write_summary("", _summary), do: :ok

  # sobelow_skip ["Traversal.FileModule"]
  defp write_summary(path, summary), do: File.write!(path, summary, [:append])
end
