defmodule Mix.Tasks.Ehos.Gen.DiagramsTest do
  # Replaces the Mix shell, which is global.
  use ExUnit.Case, async: false

  alias Mix.Tasks.Ehos.Gen.Diagrams

  @moduletag evidence: "D-107"
  # Each test's sources are in a directory named after it, which an output names in an XML
  # comment, where "--" may not be: a test's name says "checking", never "--check".
  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)

    sources = Path.join(dir, "diagrams")
    out = Path.join(dir, "img")
    File.mkdir_p!(sources)

    File.cp!(
      Ehos.Dev.path("docs/architecture/diagrams/context.svg"),
      Path.join(sources, "context.svg")
    )

    %{sources: sources, out: out, args: ["--sources", sources, "--out", out, "--skip-pages"]}
  end

  test "checking passes on the committed outputs, and writing them changes nothing" do
    outputs = Path.wildcard(Ehos.Dev.path("docs/architecture/img/*.svg"))
    before = Map.new(outputs, &{&1, File.read!(&1)})
    count = length(Path.wildcard(Ehos.Dev.path("docs/architecture/diagrams/*.svg")))
    message = "#{count} diagrams in docs/architecture/img are up to date"

    Diagrams.run(["--check"])
    assert_received {:mix_shell, :info, [^message]}

    Diagrams.run([])
    assert Map.new(outputs, &{&1, File.read!(&1)}) == before
  end

  test "writes an output and the fonts' licences beside it", %{
    sources: sources,
    out: out,
    args: args
  } do
    Diagrams.run(args)

    # The committed output, but for the source its first comment names.
    # Made from the checkout's root, so the source is named relative to it.
    source = sources |> Path.join("context.svg") |> Path.relative_to(Ehos.Dev.root())

    assert File.read!(Path.join(out, "context.svg")) ==
             String.replace(
               File.read!(Ehos.Dev.path("docs/architecture/img/context.svg")),
               "docs/architecture/diagrams/context.svg",
               source
             )

    assert File.exists?(Path.join(out, "OFL-albert-sans.txt"))
    assert File.exists?(Path.join(out, "OFL-jetbrains-mono.txt"))
  end

  test "checking fails on an output edited by hand, and writing puts it back", %{
    out: out,
    args: args
  } do
    Diagrams.run(args)
    output = Path.join(out, "context.svg")
    committed = File.read!(output)
    File.write!(output, String.replace(committed, "Governance plane", "Control plane"))

    assert_raise Mix.Error, ~r/differ from their sources/, fn ->
      Diagrams.run(["--check" | args])
    end

    Diagrams.run(args)
    assert File.read!(output) == committed
  end

  test "fails on a source that holds what is refused", %{sources: sources, args: args} do
    source = Path.join(sources, "context.svg")

    File.write!(
      source,
      String.replace(File.read!(source), "</svg>", "<script>alert(1)</script></svg>")
    )

    assert_raise Mix.Error, ~r/context.svg holds the element <script>/, fn ->
      Diagrams.run(args)
    end
  end

  test "checking fails on an output with no source, and writing removes it", %{
    out: out,
    args: args
  } do
    Diagrams.run(args)
    gone = Path.join(out, "gone.svg")
    File.cp!(Path.join(out, "context.svg"), gone)

    assert_raise Mix.Error, ~r/gone.svg has no source/, fn ->
      Diagrams.run(["--check" | args])
    end

    Diagrams.run(args)
    refute File.exists?(gone)
    Diagrams.run(["--check" | args])
  end

  test "checking fails on an SVG made by hand beside the outputs, and writing removes it", %{
    out: out,
    args: args
  } do
    Diagrams.run(args)
    drawn = Path.join(out, "drawn.svg")
    File.write!(drawn, ~s(<svg xmlns="http://www.w3.org/2000/svg"/>))

    assert_raise Mix.Error, ~r/drawn.svg has no source/, fn ->
      Diagrams.run(["--check" | args])
    end

    Diagrams.run(args)
    refute File.exists?(drawn)
  end

  test "checking the pages reads the outputs' directory it is given", %{args: args} do
    Diagrams.run(args)
    args = List.delete(args, "--skip-pages")

    assert_raise Mix.Error, ~r{/img/context.svg is linked from no page}, fn ->
      Diagrams.run(["--check" | args])
    end
  end

  test "an output is its source's however the outputs' directory is written", %{
    sources: sources,
    out: out
  } do
    args = ["--sources", sources, "--out", Path.join(out, "."), "--skip-pages"]
    Diagrams.run(args)
    Diagrams.run(["--check" | args])
    assert File.exists?(Path.join(out, "context.svg"))
  end
end
