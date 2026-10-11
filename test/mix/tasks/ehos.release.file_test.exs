defmodule Mix.Tasks.Ehos.Release.FileTest do
  # Replaces the Mix shell, which is global.
  use ExUnit.Case, async: false

  alias Mix.Tasks.Ehos.Release.File, as: ReleaseFile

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
    archive = Path.join(dir, "ehos-modules.tar.gz")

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

  @tag evidence: "D-92"
  test "the modules are deploy/tofu at the commit, the same archive every time", context do
    %{tmp_dir: dir, repository: repository, commit: commit} = context
    commit!(repository, %{"deploy/tofu/aws/main.tf" => "# a later commit\n"})
    File.write!(Path.join(repository, "deploy/tofu/oci/main.tf"), "# changed, not committed\n")

    [first, second] =
      for name <- ["first", "second"] do
        archive = Path.join(dir, "#{name}.tar.gz")
        release!(repository, commit, ["--modules", archive, "--output", Path.join(dir, name)])
        {:ok, entries} = :erl_tar.extract(String.to_charlist(archive), [:compressed, :memory])

        {File.read!(archive),
         Map.new(entries, fn {name, body} -> {List.to_string(name), body} end)}
      end

    assert elem(first, 0) == elem(second, 0)

    files = elem(first, 1)
    assert files["deploy/tofu/oci/main.tf"] == "# oci\n"
    assert files["deploy/tofu/aws/main.tf"] == "# aws\n"
    assert Map.has_key?(files, "deploy/tofu/cloud-init/k3s.yaml.tftpl")
    assert Enum.all?(Map.keys(files), &String.starts_with?(&1, "deploy/tofu/"))
  end

  @tag evidence: "D-92"
  test "refuses modules without every provider's module and the cloud-init template", context do
    %{tmp_dir: dir, repository: repository} = context
    git!(repository, ["rm", "--quiet", "deploy/tofu/cloud-init/k3s.yaml.tftpl"])
    commit = commit!(repository, %{})

    assert_raise Mix.Error, ~r/lacks deploy\/tofu\/cloud-init\/k3s\.yaml\.tftpl/, fn ->
      release!(repository, commit, ["--modules", Path.join(dir, "modules.tar.gz")])
    end
  end

  @tag evidence: "D-92"
  test "migrates when the migrations changed since the previous release's tag", context do
    %{repository: repository, commit: first} = context
    git!(repository, ["tag", "v0.1.0", first])

    readme = commit!(repository, %{"README.md" => "a change elsewhere\n"})
    refute migrates?(context, readme)

    migration = commit!(repository, %{"priv/repo/migrations/20261012_add.exs" => "# up\n"})
    assert migrates?(context, migration)

    # The release's own tag is not its previous release.
    git!(repository, ["tag", "v0.2.0", migration])
    assert migrates?(context, migration)

    # Nor is a tag of another form, though it names a higher version than v0.2.0.
    git!(repository, ["tag", "v0.3.0-rc.1", readme])
    later = commit!(repository, %{"README.md" => "another change\n"})
    refute migrates?(context, later)
  end

  @tag evidence: "D-92"
  test "a first release, with no tag before it, migrates", %{commit: commit} = context do
    assert migrates?(context, commit)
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

  defp migrates?(%{tmp_dir: dir, repository: repository}, commit) do
    output = Path.join(dir, "release-#{commit}.json")
    release!(repository, commit, ["--output", output])
    output |> File.read!() |> Jason.decode!() |> Map.fetch!("migrates")
  end

  defp release!(repository, commit, args) do
    ReleaseFile.run(["--commit", commit, "--repository", repository | args])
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
end
