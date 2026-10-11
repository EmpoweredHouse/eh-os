defmodule Mix.Tasks.Ehos.Release.File do
  @shortdoc "Writes a release's release.json: what this EHOS is, and what installs it"

  @moduledoc """
  Writes `release.json` for a release of EHOS (D-91, D-92, `docs/releases.md`): its version and
  commit, the interfaces it produces and accepts, what it requires, and what installs it — the
  image index, the chart, the OpenTofu modules, and whether it migrates the governance database.

      $ mix ehos.release.file --commit <sha> --image ghcr.io/empoweredhouse/ehos@sha256:… \\
          --chart oci://ghcr.io/empoweredhouse/charts/ehos@sha256:… --modules _build/ehos-modules.tar.gz
      $ mix ehos.release.file --commit <sha> --output _build/release.json

  CI's release job runs it on a tag, and its run started by hand shows what a tag would publish.
  The file is written from `Ehos.Version`, as the API's description of an installation is.

  The modules are `deploy/tofu` at the commit, the cloud-init template with them, archived by
  `git archive` in the checkout's layout, so each module still finds `../cloud-init/`. git gives
  every file the commit's time, so the same commit always makes the same archive, and a run by hand
  shows the SHA-256 its release will carry.

  `migrates` is read from git: `true` when `priv/repo/migrations` differs between the commit and the
  previous release's tag, the highest `vX.Y.Z` in the commit's history other than the commit's own,
  and `true` when there is no such tag, since a first release creates the database.

  ## Options

    * `--commit` — the commit the release is made from, in full (required).
    * `--image` — the image index, `ghcr.io/…@sha256:…`.
    * `--chart` — the chart, `oci://ghcr.io/…@sha256:…`.
    * `--modules` — where to write the archive of the modules, a `.tar.gz` the release attaches;
      `release.json` names it by its file name and SHA-256.
    * `--repository` — the checkout the modules and `migrates` are read from; the current
      directory by default.
    * `--output` — where to write it; `release.json` by default.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos

  @switches [
    commit: :string,
    image: :string,
    chart: :string,
    modules: :string,
    repository: :string,
    output: :string
  ]

  # The governance database's migrations, where `Ecto.Migrator` reads them for `Ehos.Repo`.
  @migrations "priv/repo/migrations"

  # What `deploy/tofu` must hold for every provider an installation may be made on (D-77, D-83):
  # each module, and the cloud-init template each one reads as `../cloud-init/`.
  @providers ["aws", "gcp", "oci"]
  @cloud_init "deploy/tofu/cloud-init/k3s.yaml.tftpl"

  @doc false
  def migrations, do: @migrations

  @doc false
  def providers, do: @providers

  @impl Mix.Task
  def run(args) do
    {opts, rest} = OptionParser.parse!(args, strict: @switches)

    if rest != [] or not is_binary(opts[:commit]) do
      Mix.raise(
        "Usage: mix ehos.release.file --commit <sha> [--image <ref>] [--chart <ref>] " <>
          "[--modules <archive>] [--repository <dir>] [--output <path>]"
      )
    end

    commit = opts[:commit]
    check_commit!(commit)
    if image = opts[:image], do: check_image!(image)
    if chart = opts[:chart], do: check_chart!(chart)
    repository = Keyword.get(opts, :repository, ".")
    modules = if path = opts[:modules], do: modules!(repository, commit, path)
    migrates = migrates!(repository, commit)

    Mix.Task.run("compile")

    output = Keyword.get(opts, :output, "release.json")

    release =
      opts
      |> Keyword.take([:commit, :image, :chart])
      |> Keyword.put(:migrates, migrates)
      |> then(&if(modules, do: Keyword.put(&1, :modules, modules), else: &1))
      |> Ehos.Version.release()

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

  # D-92: the chart too, in the form `helm pull` and `helm install` take.
  defp check_chart!(chart) do
    unless chart =~ ~r/\Aoci:\/\/[a-z0-9.\/_-]+@sha256:[0-9a-f]{64}\z/ do
      Mix.raise(
        "--chart is a chart by digest, oci://<repository>@sha256:<64 hex>, not #{inspect(chart)}"
      )
    end
  end

  defp modules!(repository, commit, path) do
    args = [
      "-C",
      repository,
      "archive",
      "--format=tar.gz",
      "--output",
      path,
      commit,
      "deploy/tofu"
    ]

    case System.cmd("git", args, stderr_to_stdout: true) do
      {_, 0} -> :ok
      {output, _} -> Mix.raise("git archive of deploy/tofu at #{commit} failed:\n#{output}")
    end

    {:ok, entries} = :erl_tar.table(String.to_charlist(path), [:compressed])
    entries = Enum.map(entries, &List.to_string/1)
    required = [@cloud_init | Enum.map(@providers, &"deploy/tofu/#{&1}/main.tf")]

    case required -- entries do
      [] -> %{"asset" => Path.basename(path), "sha256" => hash(path)}
      missing -> Mix.raise("deploy/tofu at #{commit} lacks #{Enum.join(missing, ", ")}")
    end
  end

  defp hash(path) do
    path
    |> File.stream!(65_536)
    |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
    |> :crypto.hash_final()
    |> Base.encode16(case: :lower)
  end

  defp migrates!(repository, commit) do
    case previous_release(repository, commit) do
      nil ->
        true

      tag ->
        case System.cmd(
               "git",
               ["-C", repository, "diff", "--quiet", tag, commit, "--", @migrations],
               stderr_to_stdout: true
             ) do
          {_, 0} -> false
          {_, 1} -> true
          {output, _} -> Mix.raise("git diff #{tag} #{commit} failed:\n#{output}")
        end
    end
  end

  # The highest `vX.Y.Z` tag the commit's history holds, the commit itself excepted: a release's
  # own tag, or a later one on the same commit, is not its previous release.
  defp previous_release(repository, commit) do
    args = ["-C", repository, "tag", "--list", "v*", "--merged", commit, "--no-contains", commit]

    case System.cmd("git", args, stderr_to_stdout: true) do
      {output, 0} ->
        output
        |> String.split("\n", trim: true)
        |> Enum.flat_map(&release_tag/1)
        |> Enum.max_by(&elem(&1, 0), Version, fn -> {nil, nil} end)
        |> elem(1)

      {output, _} ->
        Mix.raise("git tag --merged #{commit} failed in #{repository}:\n#{output}")
    end
  end

  defp release_tag("v" <> version = tag) do
    with true <- version =~ ~r/\A\d+\.\d+\.\d+\z/,
         {:ok, version} <- Version.parse(version) do
      [{version, tag}]
    else
      _ -> []
    end
  end

  defp release_tag(_tag), do: []
end
