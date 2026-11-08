defmodule Mix.Tasks.Ehos.Release.FileTest do
  # Replaces the Mix shell, which is global.
  use ExUnit.Case, async: false

  import Hammox

  alias Ehos.Version.HistoryMock
  alias Mix.Tasks.Ehos.Release.File, as: ReleaseFile

  setup :verify_on_exit!

  @moduletag evidence: "D-91"
  @moduletag :tmp_dir

  @image "ghcr.io/empoweredhouse/ehos@sha256:" <> String.duplicate("0f", 32)
  @chart "oci://ghcr.io/empoweredhouse/charts/ehos@sha256:" <> String.duplicate("1e", 32)

  setup %{tmp_dir: dir} do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)

    repository = Path.join(dir, "repository")
    File.mkdir_p!(repository)
    git!(repository, ["init", "--quiet"])

    modules =
      for provider <- ReleaseFile.providers(), into: %{} do
        {"deploy/tofu/#{provider}/main.tf", "# #{provider}\n"}
      end

    commit = commit!(repository, Map.put(modules, "deploy/tofu/cloud-init/k3s.yaml.tftpl", "#\n"))

    %{repository: repository, commit: commit}
  end

  test "writes what Ehos.Version says, with the commit and what installs it", context do
    %{tmp_dir: dir, repository: repository, commit: commit} = context
    output = Path.join(dir, "release.json")
    archive = archive!(repository, commit, Path.join(dir, "ehos-modules.tar.gz"))

    ReleaseFile.run(
      ["--commit", commit, "--image", @image, "--chart", @chart, "--modules", archive] ++
        ["--repository", repository, "--output", output]
    )

    assert_received {:mix_shell, :info, ["wrote " <> ^output]}

    modules = %{
      "asset" => "ehos-modules.tar.gz",
      "sha256" => :sha256 |> :crypto.hash(File.read!(archive)) |> Base.encode16(case: :lower)
    }

    assert output |> File.read!() |> Jason.decode!() ==
             Ehos.Version.release(
               commit: commit,
               image: @image,
               chart: @chart,
               modules: modules,
               migrates: true
             )
  end

  # What the release job's Package does, and what a run by hand relies on to show the release's
  # SHA-256: `git archive` of a commit, whatever the working tree or later commits hold.
  @tag evidence: "D-92"
  test "git archive of deploy/tofu at a commit is the same archive every time", context do
    %{tmp_dir: dir, repository: repository, commit: commit} = context
    commit!(repository, %{"deploy/tofu/aws/main.tf" => "# a later commit\n"})
    File.write!(Path.join(repository, "deploy/tofu/oci/main.tf"), "# changed, not committed\n")

    first = archive!(repository, commit, Path.join(dir, "first.tar.gz"))
    second = archive!(repository, commit, Path.join(dir, "second.tar.gz"))
    assert File.read!(first) == File.read!(second)

    {:ok, entries} = :erl_tar.extract(String.to_charlist(first), [:compressed, :memory])
    files = Map.new(entries, fn {name, body} -> {List.to_string(name), body} end)
    assert files["deploy/tofu/oci/main.tf"] == "# oci\n"
    assert files["deploy/tofu/aws/main.tf"] == "# aws\n"

    release!(repository, commit, ["--modules", first, "--output", Path.join(dir, "release.json")])
  end

  @tag evidence: "D-92"
  test "refuses modules without every provider's module and the cloud-init template", context do
    %{tmp_dir: dir, repository: repository} = context
    git!(repository, ["rm", "--quiet", "deploy/tofu/cloud-init/k3s.yaml.tftpl"])
    commit = commit!(repository, %{})
    archive = archive!(repository, commit, Path.join(dir, "modules.tar.gz"))

    assert_raise Mix.Error, ~r/lacks deploy\/tofu\/cloud-init\/k3s\.yaml\.tftpl/, fn ->
      release!(repository, commit, ["--modules", archive])
    end
  end

  @tag evidence: "D-92"
  test "refuses modules that would write outside deploy/tofu/, or a link", context do
    %{tmp_dir: dir, repository: repository, commit: commit} = context
    good = archive!(repository, commit, Path.join(dir, "good.tar.gz"))
    {:ok, entries} = :erl_tar.extract(String.to_charlist(good), [:compressed, :memory])

    for {name, entry} <- [
          {"deploy/elsewhere.tf", {~c"deploy/elsewhere.tf", "#"}},
          {"deploy/tofu/../../escape.tf", {~c"deploy/tofu/../../escape.tf", "#"}}
        ] do
      archive = Path.join(dir, "bad.tar.gz")
      :ok = :erl_tar.create(String.to_charlist(archive), [entry | entries], [:compressed])

      assert_raise Mix.Error,
                   ~r/not a file or directory under deploy\/tofu\/: #{Regex.escape(name)}/,
                   fn ->
                     release!(repository, commit, ["--modules", archive])
                   end
    end

    linked = Path.join(dir, "linked")
    File.mkdir_p!(Path.join(linked, "deploy/tofu"))
    File.ln_s!("/etc/passwd", Path.join(linked, "deploy/tofu/link"))
    archive = Path.join(dir, "link.tar.gz")

    {_, 0} =
      System.cmd("tar", ["-czf", archive, "-C", linked, "deploy"],
        env: [{"COPYFILE_DISABLE", "1"}]
      )

    assert_raise Mix.Error, ~r/under deploy\/tofu\/: deploy\/tofu\/link/, fn ->
      release!(repository, commit, ["--modules", archive])
    end
  end

  test "refuses modules that are not a .tar.gz, or not there", context do
    %{tmp_dir: dir, repository: repository, commit: commit} = context
    plain = Path.join(dir, "plain.tar.gz")
    File.write!(plain, "not an archive")

    assert_raise Mix.Error, ~r/is not a \.tar\.gz/, fn ->
      release!(repository, commit, ["--modules", plain])
    end

    assert_raise Mix.Error, ~r/missing\.tar\.gz is not a file/, fn ->
      release!(repository, commit, ["--modules", Path.join(dir, "missing.tar.gz")])
    end
  end

  @tag evidence: "D-92"
  test "migrates when the migrations changed since the previous published release", context do
    %{repository: repository, commit: commit} = context
    mock_tags_before(repository, commit, ["v0.1.0"])
    mock_changed?(repository, "v0.1.0", commit, true)
    assert migrates?(context, ["v0.1.0"])

    mock_tags_before(repository, commit, ["v0.1.0"])
    mock_changed?(repository, "v0.1.0", commit, false)
    refute migrates?(context, ["v0.1.0"])
  end

  # git lists tags by name; the previous release is the highest version, wherever it is in the
  # history, and a tag that is not `vX.Y.Z` is no release.
  @tag evidence: "D-92"
  test "the previous release is the highest published version before the commit", context do
    %{repository: repository, commit: commit} = context
    released = ["v0.2.0", "v0.10.0", "v0.9.1", "v1.0", "vnext"]
    mock_tags_before(repository, commit, ["v0.10.0", "v0.2.0", "v0.9.1", "v1.0", "vnext"])
    mock_changed?(repository, "v0.10.0", commit, false)

    refute migrates?(context, released)
  end

  # v0.2.0 was tagged and its release stopped: an upgrade from v0.1.0 to the next one runs the
  # migration v0.2.0 added, so the next one says it migrates.
  @tag evidence: "D-92"
  test "a tag whose release was not published is not a previous release", context do
    %{repository: repository, commit: commit} = context
    mock_tags_before(repository, commit, ["v0.1.0", "v0.2.0"])
    mock_changed?(repository, "v0.1.0", commit, true)

    assert migrates?(context, ["v0.1.0"])
  end

  @tag evidence: "D-92"
  test "a first release, with no release before it, migrates", context do
    %{repository: repository, commit: commit} = context
    assert migrates?(context, [])

    # A published release that is not in the commit's history is not before it.
    mock_tags_before(repository, commit, [])
    assert migrates?(context, ["v0.1.0"])
  end

  test "stops when git cannot read the history", context do
    %{repository: repository, commit: commit} = context
    expect(HistoryMock, :tags_before, fn ^repository, ^commit -> {:error, "fatal: no tags"} end)

    assert_raise Mix.Error, ~r/git tag --merged #{commit} failed in .*:\nfatal: no tags/, fn ->
      migrates?(context, ["v0.1.0"])
    end

    mock_tags_before(repository, commit, ["v0.1.0"])

    expect(HistoryMock, :changed?, fn ^repository, "v0.1.0", ^commit, _path ->
      {:error, "fatal: bad revision"}
    end)

    assert_raise Mix.Error, ~r/git diff v0\.1\.0 #{commit} failed:\nfatal: bad revision/, fn ->
      migrates?(context, ["v0.1.0"])
    end
  end

  test "reads the migrations where Ecto.Migrator does for Ehos.Repo, and every provider" do
    assert Ehos.Repo
           |> Ecto.Migrator.migrations_path()
           |> Path.relative_to(Application.app_dir(:ehos)) == ReleaseFile.migrations()

    providers =
      for path <- Path.wildcard("deploy/tofu/*/main.tf"),
          do: path |> Path.dirname() |> Path.basename()

    assert Enum.sort(providers) == ReleaseFile.providers()
  end

  test "refuses a run without a commit" do
    assert_raise Mix.Error, ~r/Usage/, fn -> ReleaseFile.run(["--image", @image]) end
  end

  test "refuses a commit that is empty or shortened", %{commit: commit} do
    for commit <- ["", String.slice(commit, 0, 7), String.upcase(commit)] do
      assert_raise Mix.Error, ~r/full commit/, fn ->
        ReleaseFile.run(["--commit", commit, "--image", @image])
      end
    end
  end

  test "refuses an image named by tag rather than by digest", %{commit: commit} do
    assert_raise Mix.Error, ~r/by digest/, fn ->
      ReleaseFile.run(["--commit", commit, "--image", "ghcr.io/empoweredhouse/ehos:main"])
    end
  end

  @tag evidence: "D-92"
  test "refuses a chart named by version, or without oci://", %{commit: commit} do
    for chart <- [
          "oci://ghcr.io/empoweredhouse/charts/ehos:0.5.0",
          String.replace_prefix(@chart, "oci://", "")
        ] do
      assert_raise Mix.Error, ~r/chart by digest/, fn ->
        ReleaseFile.run(["--commit", commit, "--chart", chart])
      end
    end
  end

  defp migrates?(%{tmp_dir: dir, repository: repository, commit: commit}, released) do
    output = Path.join(dir, "release.json")
    released = Enum.flat_map(released, &["--released", &1])
    release!(repository, commit, ["--output", output | released])
    output |> File.read!() |> Jason.decode!() |> Map.fetch!("migrates")
  end

  defp release!(repository, commit, args) do
    ReleaseFile.run(["--commit", commit, "--repository", repository | args])
  end

  # As the release job's Package makes it.
  defp archive!(repository, commit, path) do
    git!(repository, ["archive", "--format=tar.gz", "--output", path, commit, "deploy/tofu"])
    path
  end

  defp commit!(repository, files) do
    for {path, body} <- files do
      path = Path.join(repository, path)
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, body)
    end

    git!(repository, ["add", "--all"])
    git!(repository, ["commit", "--quiet", "--allow-empty", "--message", "a change"])
    git!(repository, ["rev-parse", "HEAD"])
  end

  # The user's own git configuration is left out: no signing, no hooks, a fixed author.
  defp git!(repository, args) do
    config = [
      "-c",
      "user.name=EHOS",
      "-c",
      "user.email=ehos@example.com",
      "-c",
      "commit.gpgsign=false",
      "-c",
      "tag.gpgsign=false",
      "-c",
      "core.hooksPath=/dev/null"
    ]

    {output, 0} = System.cmd("git", ["-C", repository | config ++ args], stderr_to_stdout: true)
    String.trim(output)
  end

  defp mock_tags_before(repository, commit, tags) do
    expect(HistoryMock, :tags_before, fn ^repository, ^commit -> {:ok, tags} end)
  end

  defp mock_changed?(repository, tag, commit, changed?) do
    expect(HistoryMock, :changed?, fn ^repository, ^tag, ^commit, "priv/repo/migrations" ->
      {:ok, changed?}
    end)
  end
end
