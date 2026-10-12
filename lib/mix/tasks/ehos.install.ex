defmodule Mix.Tasks.Ehos.Install do
  @shortdoc "Installs or upgrades EHOS on an installation's server"

  @moduledoc """
  Installs, or upgrades, EHOS on the server `mix ehos.server` made, from this machine, through
  the tunnel `mix ehos.server tunnel` opened (D-79).

      $ GHCR_TOKEN=… mix ehos.install --digest sha256:…

  It installs CloudNativePG, cert-manager and trust-manager, the installation's CA, and the chart
  with the published image of that digest, then waits until the console answers at
  `https://ehos.<a-b-c-d>.sslip.io`. Running it again with another digest upgrades EHOS; with
  the same one, it changes nothing. See `EhosPlatform.Install.server/1`.

  ## Options

    * `--digest` — the image's index, `sha256:…`, from the summary of CI's Publish index job.
    * `--name` — the installation, `trial` unless given.
    * `--host` — the console's host, instead of the one the server's address gives.

  `GHCR_TOKEN` is a classic GitHub token with `read:packages` alone, needed the first time and to
  replace the credential; `GHCR_USERNAME` is its user, the GitHub CLI's unless set.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias EhosPlatform.Install

  @switches [digest: :string, name: :string, host: :string]

  @impl Mix.Task
  def run(args) do
    {options, rest} = OptionParser.parse!(args, strict: @switches)
    if rest != [], do: Mix.raise("Usage: mix ehos.install --digest sha256:… [--name NAME]")
    progress = fn line -> Mix.shell().info([:cyan, "==> ", :reset, line]) end

    case Install.server(options ++ [progress: progress, source: Ehos.Dev.source()]) do
      {:ok, message} -> Mix.shell().info(message)
      {:error, message} -> Mix.raise(message)
    end
  end
end
