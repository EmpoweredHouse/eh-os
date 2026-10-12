defmodule Mix.Tasks.Ehos.Server.Check do
  @shortdoc "Makes a server from nothing, installs EHOS, deploys an application and checks it"

  @moduledoc """
  Stage 10's checks on a server made from nothing, without a person (#259, D-85): the server,
  the tunnel, EHOS by digest, `ehos-ledger` deployed through the console's functions, the
  governance plane down, G-23 measured and a restart, each step timed. See
  `Ehos.Dev.ServerCheck`. CI's Server check workflow runs it; it runs from a workstation too.

      $ mix ehos.server.check --digest sha256:…   # make the server and check it
      $ mix ehos.server.check down                # remove it, if one was made

  The server stays after the checks, whatever they found, until `down`, which asks nothing and
  succeeds when nothing was made: run it after every check.

  Nothing is asked and nothing read from a keychain. It needs, in its environment:

    * `EHOS_STATE_PASSPHRASE`, which encrypts OpenTofu's state;
    * `GHCR_TOKEN`, a token that reads both EHOS's and ehos-ledger's packages, and
      `GHCR_USERNAME`, its user;
    * the provider's credentials: on Oracle, `~/.oci/config`, or `OCI_TENANCY_OCID`,
      `OCI_USER_OCID`, `OCI_FINGERPRINT`, `OCI_REGION` and `OCI_PRIVATE_KEY`, from which it is
      written (`Ehos.Dev.ServerCheck.oci_credentials/1`); on AWS and GCP, as `mix ehos.server`
      reads them.

  ## Options

    * `--digest` — EHOS's image index, `sha256:…`, from the summary of CI's Publish index job.
    * `--name` — the installation, `#{Ehos.Dev.ServerCheck.default_name()}` unless given.
    * `--ssh-key` — the key to log in with, `~/.ssh/ehos_<name>` unless given; made when missing.
    * `--summary` — a file the run's Markdown summary is appended to. Unless given,
      `GITHUB_STEP_SUMMARY` when set, as in a GitHub Actions job.
    * `--provider`, `--region`, `--aws-profile`, `--gcp-project`, `--ssh-from`,
      `--availability-domain` — as for `mix ehos.server up`.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.ServerCheck
  alias EhosPlatform.Install

  @switches [
    digest: :string,
    name: :string,
    provider: :string,
    region: :string,
    aws_profile: :string,
    gcp_project: :string,
    ssh_key: :string,
    ssh_from: :keep,
    availability_domain: :integer,
    summary: :string
  ]

  @usage "Usage: mix ehos.server.check --digest sha256:… | mix ehos.server.check down"

  @impl Mix.Task
  def run(args) do
    {options, commands} = OptionParser.parse!(args, strict: @switches)
    progress = fn line -> Mix.shell().info([:cyan, "==> ", :reset, line]) end
    name = Keyword.get(options, :name, ServerCheck.default_name())

    opts =
      options
      |> Keyword.take([
        :digest,
        :provider,
        :region,
        :aws_profile,
        :gcp_project,
        :availability_domain
      ])
      |> Keyword.merge(name: name, progress: progress)
      |> Keyword.put(:ssh_from, Keyword.get_values(options, :ssh_from))

    result =
      with :ok <- ServerCheck.oci_credentials(), do: command(commands, options, opts)

    case result do
      :ok -> :ok
      {:error, message} -> Mix.raise(message)
    end
  end

  defp command(["down"], _options, opts) do
    with {:ok, message} <- ServerCheck.down(opts), do: Mix.shell().info(message)
  end

  defp command([], options, opts) do
    if is_nil(opts[:digest]), do: Mix.raise(@usage)

    # Checked before a server is made, which a digest refused only at the install would waste.
    case Install.digest(opts[:digest]) do
      {:ok, _digest} -> :ok
      {:error, message} -> Mix.raise(message)
    end

    key = Keyword.get(options, :ssh_key, "~/.ssh/ehos_#{opts[:name]}")

    with {:ok, key} <- ServerCheck.ssh_key(key) do
      {outcome, steps} = ServerCheck.run(Keyword.put(opts, :ssh_key, key))
      summary = ServerCheck.summary(steps, Keyword.take(opts, [:digest, :provider]))
      Mix.shell().info(summary)
      write_summary(options[:summary] || System.get_env("GITHUB_STEP_SUMMARY"), summary)

      case outcome do
        :ok ->
          :ok

        :error ->
          failed = Enum.find(steps, &(&1.outcome == :failed))
          {:error, "#{failed.title} failed:\n#{failed.detail}"}
      end
    end
  end

  defp command(_other, _options, _opts), do: Mix.raise(@usage)

  # sobelow_skip ["Traversal.FileModule"]
  defp write_summary(nil, _summary), do: :ok
  defp write_summary("", _summary), do: :ok

  # sobelow_skip ["Traversal.FileModule"]
  defp write_summary(path, summary), do: File.write!(path, summary, [:append])
end
