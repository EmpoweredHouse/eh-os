defmodule Mix.Tasks.Ehos.Server do
  @shortdoc "Makes, reaches and removes an installation's server in Oracle Cloud, AWS or GCP"

  @moduledoc """
  Makes, reaches and removes the server under an installation (D-77), in Oracle Cloud, AWS or
  GCP (D-83). **AWS and GCP have not run against the providers yet.**

      $ mix ehos.server up               # make the server and wait until k3s is installed
      $ mix ehos.server tunnel           # open an SSH tunnel to its API server, write a kubeconfig
      $ mix ehos.server tunnel --close   # close it
      $ mix ehos.server status           # its address, its first boot and its node
      $ mix ehos.server down             # remove everything `up` made, after asking

  It needs `EHOS_STATE_PASSPHRASE`, which encrypts OpenTofu's state, an SSH key,
  `~/.ssh/ehos_oci` unless `--ssh-key` names another, and the provider's credentials where its own
  tools keep them: an API key in `~/.oci/config`, an AWS profile in `~/.aws`, or Google's
  Application Default Credentials (`gcloud auth application-default login`). The installation's
  files are in `~/.ehos/<name>`; see `Ehos.Dev.Server`.

  ## Options

    * `--name` — the installation, `trial` unless given.
    * `--provider` — `oci`, `aws` or `gcp`; Oracle's unless given. `up` records where it made
      the server (provider, account, region) and every command after reads it: an installation
      stays there, and another provider, account or region is refused.
    * `--region` — on AWS and GCP, `eu-central-1` and `europe-west3` unless given; `up` keeps the
      one it used before. On Oracle it is the profile's.
    * `--aws-profile` — the AWS profile; unless given, the one `up` used before, then
      `AWS_PROFILE`, then `default`.
    * `--gcp-project` — the GCP project; unless given, the one `up` used before, then
      `GOOGLE_CLOUD_PROJECT`.
    * `--ssh-key` — the private key to log in with; its `.pub` is put on the server.
    * `--ssh-from` — an IPv4 CIDR block SSH is admitted from, or an address alone; repeat it for
      several. A value that is neither is refused before anything is planned. By default, this
      machine's public address. Each `up` replaces the blocks admitted before, so give all of
      them every time.
    * `--availability-domain` — which of the region's availability domains, or zones on AWS and
      GCP, from 0; `up` keeps the one it used before unless this is given.
    * `--replace` — with `up`, let it remove or replace the server when the plan says so; without
      it, `up` refuses such a plan and changes nothing.
    * `--port` — the tunnel's local port, 16443 unless given.
    * `--close` — with `tunnel`, close it.
    * `--yes` — with `down`, do not ask.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.Server

  @switches [
    name: :string,
    provider: :string,
    region: :string,
    aws_profile: :string,
    gcp_project: :string,
    ssh_key: :string,
    ssh_from: :keep,
    availability_domain: :integer,
    port: :integer,
    close: :boolean,
    replace: :boolean,
    yes: :boolean
  ]

  @impl Mix.Task
  def run(args) do
    {options, commands} = OptionParser.parse!(args, strict: @switches)
    progress = fn line -> Mix.shell().info([:cyan, "==> ", :reset, line]) end

    opts =
      options
      |> Keyword.take([
        :name,
        :provider,
        :region,
        :aws_profile,
        :gcp_project,
        :ssh_key,
        :availability_domain,
        :port,
        :replace
      ])
      |> Keyword.put(:ssh_from, Keyword.get_values(options, :ssh_from))
      |> Keyword.put(:progress, progress)

    case command(commands, options, opts) do
      {:ok, message} -> Mix.shell().info(message)
      {:error, message} -> Mix.raise(message)
    end
  end

  defp command(["up"], _options, opts), do: Server.up(opts)

  defp command(["tunnel"], options, opts),
    do: if(options[:close], do: Server.close_tunnel(opts), else: Server.tunnel(opts))

  defp command(["status"], _options, opts), do: Server.status(opts)

  defp command(["down"], options, opts),
    do: if(confirmed?(options), do: Server.down(opts), else: {:ok, "Nothing removed"})

  defp command(_other, _options, _opts),
    do: Mix.raise("Usage: mix ehos.server up | tunnel [--close] | status | down")

  defp confirmed?(options) do
    name = Keyword.get(options, :name, "trial")

    options[:yes] ||
      Mix.shell().yes?("Remove the server ehos-#{name}, its network and everything on it?")
  end
end
