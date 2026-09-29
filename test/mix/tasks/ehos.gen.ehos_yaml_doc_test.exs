defmodule Mix.Tasks.Ehos.Gen.EhosYamlDocTest do
  # Replaces the Mix shell, which is global.
  use ExUnit.Case, async: false

  alias Mix.Tasks.Ehos.Gen.EhosYamlDoc

  @moduletag evidence: "D-51"
  @moduletag :tmp_dir

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  test "--check passes on the committed page, and writing it changes nothing" do
    before = File.read!("docs/ehos-yaml.md")

    EhosYamlDoc.run(["--check"])
    assert_received {:mix_shell, :info, ["docs/ehos-yaml.md is up to date"]}

    EhosYamlDoc.run([])
    assert File.read!("docs/ehos-yaml.md") == before
  end

  test "--check fails on a table edited by hand, and writing puts it back", %{tmp_dir: dir} do
    page = Path.join(dir, "ehos-yaml.md")
    committed = File.read!("docs/ehos-yaml.md")
    File.write!(page, String.replace(committed, "| `health.live` |", "| `health.alive` |"))

    assert_raise Mix.Error, ~r/differs from the schemas/, fn ->
      EhosYamlDoc.run(["--check", "--page", page])
    end

    EhosYamlDoc.run(["--page", page])
    assert File.read!(page) == committed
  end

  test "fails on a page with no place for a table", %{tmp_dir: dir} do
    page = Path.join(dir, "ehos-yaml.md")
    File.write!(page, "Nothing generated here.\n")

    assert_raise Mix.Error, ~r/no place for the fields of ehos.yaml\/v1/, fn ->
      EhosYamlDoc.run(["--page", page])
    end
  end
end
