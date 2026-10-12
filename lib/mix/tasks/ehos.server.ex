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
  files are in `~/.ehos/<name>`; see `EhosPlatform.Server`.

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
    * `--ocpus` and `--memory-gb` — on Oracle, the server's OCPUs and memory in GB, 2 and 12
      unless given (D-84). Oracle's Always Free tier covers 2 OCPUs and 12 GB in all, so two
      installations in one free account take 1 and 6 each.
    * `--instance-type` — on AWS, the EC2 instance type, an arm64 one, `t4g.large` unless given;
      on GCP, the machine type, of an x86 series that takes a pd-balanced disk (E2, N2, C3 and
      the like), `e2-standard-2` unless given (D-83, D-84).
    * Each size option is kept by `up` until another is given, as the availability domain is.
      Another size resizes the server in place, which restarts it; a size the plan can only reach
      by replacing the server is refused without `--replace`.
    * `--replace` — with `up`, let it remove or replace the server when the plan says so; without
      it, `up` refuses such a plan and changes nothing.
    * `--port` — the tunnel's local port; unless given, the one this installation's open tunnel
      holds, else the first from 16443 that no other installation's open tunnel holds.
    * `--close` — with `tunnel`, close it.
    * `--yes` — with `down`, do not ask.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias EhosPlatform.Server

  @switches [
    name: :string,
    provider: :string,
    region: :string,
    aws_profile: :string,
    gcp_project: :string,
    ssh_key: :string,
    ssh_from: :keep,
    availability_domain: :integer,
    ocpus: :integer,
    memory_gb: :integer,
    instance_type: :string,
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
        :ocpus,
        :memory_gb,
        :instance_type,
        :port,
        :replace
      ])
      |> Keyword.put(:ssh_from, Keyword.get_values(options, :ssh_from))
      |> Keyword.put(:progress, progress)
      |> Keyword.put(:source, Ehos.Dev.source())

    # The size is the server's, which only `up` changes; another command would ignore it.
    resized? = Enum.any?([:ocpus, :memory_gb, :instance_type], &Keyword.has_key?(options, &1))

    result =
      if resized? and commands != ["up"],
        do:
          {:error,
           "--ocpus, --memory-gb and --instance-type are for `up`, which resizes the server"},
        else: command(commands, options, opts)

    case result do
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
