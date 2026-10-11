defmodule Mix.Tasks.Ehos.Release.File do
  @shortdoc "Writes a release's release.json: what this EHOS produces, accepts and requires"

  @moduledoc """
  Writes `release.json` for a release of EHOS (D-91, `docs/releases.md`): its version and commit,
  the interfaces it produces and accepts, what it requires, and the image index it names.

      $ mix ehos.release.file --commit <sha> --image ghcr.io/empoweredhouse/ehos@sha256:…
      $ mix ehos.release.file --commit <sha> --output _build/release.json

  CI's release job runs it on a tag, and its run started by hand shows what a tag would publish.
  The file is written from `Ehos.Version`, as the API's description of an installation is.

  ## Options

    * `--commit` — the commit the release is made from, in full (required).
    * `--image` — the image index, `ghcr.io/…@sha256:…`.
    * `--output` — where to write it; `release.json` by default.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos

  @switches [commit: :string, image: :string, output: :string]

  @impl Mix.Task
  def run(args) do
    {opts, rest} = OptionParser.parse!(args, strict: @switches)

    if rest != [] or not is_binary(opts[:commit]) do
      Mix.raise("Usage: mix ehos.release.file --commit <sha> [--image <ref>] [--output <path>]")
    end

    check_commit!(opts[:commit])
    if image = opts[:image], do: check_image!(image)

    Mix.Task.run("compile")

    output = Keyword.get(opts, :output, "release.json")
    release = Ehos.Version.release(Keyword.take(opts, [:commit, :image]))
    File.write!(output, Jason.encode_to_iodata!(release, pretty: true))
    Mix.shell().info("wrote #{output}")
  end

  # A release names its commit in full; an empty `$COMMIT` in a script must not pass as one.
  defp check_commit!(commit) do
    unless commit =~ ~r/\A[0-9a-f]{40}\z/ do
      Mix.raise("--commit is a full commit, 40 lowercase hex characters, not #{inspect(commit)}")
    end
  end

  # D-79: an installation goes by the image's digest, so the release names it by digest alone.
  defp check_image!(image) do
    unless image =~ ~r/\A[a-z0-9.\/_-]+@sha256:[0-9a-f]{64}\z/ do
      Mix.raise(
        "--image is an image by digest, <repository>@sha256:<64 hex>, not #{inspect(image)}"
      )
    end
  end
end
