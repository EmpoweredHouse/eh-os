defmodule Mix.Tasks.Ehos.Release.File do
  @shortdoc "Writes a release's release.json: what this EHOS is, and what installs it"

  @moduledoc """
  Writes `release.json` for a release of EHOS (D-91, D-92, `docs/releases.md`): its version and
  commit, the interfaces it produces and accepts, what it requires, and what installs it — the
  image index, the chart, the OpenTofu modules, and whether it migrates the governance database.

      $ mix ehos.release.file --commit <sha> --image ghcr.io/empoweredhouse/ehos@sha256:… \\
          --chart oci://ghcr.io/empoweredhouse/charts/ehos@sha256:… --modules ehos-modules.tar.gz \\
          --released v0.5.0 --released v0.6.0
      $ mix ehos.release.file --commit <sha> --output _build/release.json

  CI's release job runs it on a tag, and its run started by hand shows what a tag would publish.
  The file is written from `Ehos.Version`, as the API's description of an installation is.

  The modules are an archive of `deploy/tofu` the release job made with `git archive`: it is
  refused unless it holds every provider's module and the cloud-init template, and nothing outside
  `deploy/tofu/`, and named by its file name and SHA-256.

  `migrates` is read from git: `true` when `priv/repo/migrations` differs between the commit and the
  previous release, the highest of the `--released` tags in the commit's history other than the
  commit's own, and `true` when there is none, since a first release creates the database. Only
  releases that were published count: an upgrade passes over a tag whose release stopped as if it
  were not there, so its migrations count towards the next release.

  ## Options

    * `--commit` — the commit the release is made from, in full (required).
    * `--image` — the image index, `ghcr.io/…@sha256:…`.
    * `--chart` — the chart, `oci://ghcr.io/…@sha256:…`.
    * `--modules` — the archive of the modules, a `.tar.gz` the release attaches.
    * `--released` — the tag of a published release, `vX.Y.Z`; given once per release.
    * `--repository` — the checkout `migrates` is read from; the current directory by default.
    * `--output` — where to write it; `release.json` by default.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos

  @switches [
    commit: :string,
    image: :string,
    chart: :string,
    modules: :string,
    released: :keep,
    repository: :string,
    output: :string
  ]

  # The governance database's migrations, where `Ecto.Migrator` reads them for `Ehos.Repo`.
  @migrations "priv/repo/migrations"

  # What `deploy/tofu` must hold for every provider an installation may be made on (D-77, D-83,
  # D-127): each module, and the cloud-init template each one reads as `../cloud-init/`.
  @providers ["aws", "gcp", "oci", "ovh"]
  @cloud_init "deploy/tofu/cloud-init/k3s.yaml.tftpl"

  @doc false
  @spec migrations() :: String.t()
  def migrations, do: @migrations

  @doc false
  @spec providers() :: [String.t()]
  def providers, do: @providers

  @impl Mix.Task
  def run(args) do
    {opts, rest} = OptionParser.parse!(args, strict: @switches)

    if rest != [] or not is_binary(opts[:commit]) do
      Mix.raise(
        "Usage: mix ehos.release.file --commit <sha> [--image <ref>] [--chart <ref>] " <>
          "[--modules <archive>] [--released <tag>]... [--repository <dir>] [--output <path>]"
      )
    end

    commit = opts[:commit]
    check_commit!(commit)
    if image = opts[:image], do: check_image!(image)
    if chart = opts[:chart], do: check_chart!(chart)
    repository = Keyword.get(opts, :repository, ".")
    modules = if path = opts[:modules], do: modules!(path)
    migrates = migrates!(repository, commit, Keyword.get_values(opts, :released))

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

  defp modules!(path) do
    unless File.regular?(path), do: Mix.raise("--modules #{path} is not a file")

    entries =
      case :erl_tar.table(String.to_charlist(path), [:compressed, :verbose]) do
        {:ok, entries} -> Enum.map(entries, &{List.to_string(elem(&1, 0)), elem(&1, 1)})
        {:error, reason} -> Mix.raise("--modules #{path} is not a .tar.gz: #{inspect(reason)}")
      end

    case Enum.reject(entries, &inside?/1) do
      [] ->
        :ok

      outside ->
        Mix.raise(
          "--modules #{path} holds what is not a file or directory under deploy/tofu/: " <>
            Enum.map_join(outside, ", ", &elem(&1, 0))
        )
    end

    required = [@cloud_init | Enum.map(@providers, &"deploy/tofu/#{&1}/main.tf")]

    case required -- Enum.map(entries, &elem(&1, 0)) do
      [] -> %{"asset" => Path.basename(path), "sha256" => hash(path)}
      missing -> Mix.raise("--modules #{path} lacks #{Enum.join(missing, ", ")}")
    end
  end

  # Unpacked where its reader chooses, the archive writes only files and directories under
  # deploy/tofu/, as in the checkout: no `..`, no link. `git archive` lists the directories above
  # it too, and the commit in a pax global header, which `:erl_tar` lists as an entry of its own.
  defp inside?({"pax_global_header", :unknown}), do: true
  defp inside?({name, :directory}) when name in ["deploy", "deploy/tofu"], do: true

  defp inside?({"deploy/tofu/" <> rest, type}) when type in [:regular, :directory],
    do: ".." not in Path.split(rest)

  defp inside?(_entry), do: false

  defp hash(path) do
    path
    |> File.stream!(65_536)
    |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
    |> :crypto.hash_final()
    |> Base.encode16(case: :lower)
  end

  defp migrates!(repository, commit, released) do
    case previous_release(repository, commit, released) do
      nil ->
        true

      tag ->
        migrations_changed!(repository, tag, commit)
    end
  end

  defp migrations_changed!(repository, tag, commit) do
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

  # The highest released `vX.Y.Z` tag the commit's history holds, the commit itself excepted: a
  # release's own tag, or a later one on the same commit, is not its previous release.
  defp previous_release(_repository, _commit, []), do: nil

  defp previous_release(repository, commit, released) do
    args = ["-C", repository, "tag", "--list", "v*", "--merged", commit, "--no-contains", commit]

    case System.cmd("git", args, stderr_to_stdout: true) do
      {output, 0} ->
        output
        |> String.split("\n", trim: true)
        |> Enum.filter(&(&1 in released))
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
