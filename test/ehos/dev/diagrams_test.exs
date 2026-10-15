defmodule Ehos.Dev.DiagramsTest do
  use ExUnit.Case, async: true

  alias Ehos.Dev.Diagrams

  @moduletag evidence: "D-107"

  @glossary ["application", "governance plane", "operator", "resource binding"]

  setup_all do
    %{design: Diagrams.design()}
  end

  # A source that holds nothing refused: one part, one connector on a mask's label.
  defp source(body, header \\ []) do
    header =
      Keyword.merge(
        [title: "A part", desc: "One part.", words: "application", technical: "Kubernetes"],
        header
      )

    lines = for {key, value} <- header, do: "<!-- #{key}: #{value} -->\n"

    IO.iodata_to_binary([
      lines,
      ~s(<svg viewBox="0 0 400 200" xmlns="http://www.w3.org/2000/svg">\n),
      body,
      "\n</svg>\n"
    ])
  end

  @part ~s(<rect class="n-back" x="40" y="40" width="120" height="60" rx="6"/>
<text class="name" x="100" y="70" text-anchor="middle">Client application</text>)

  @connector ~s(<line class="arr" x1="160" y1="70" x2="240" y2="70"/>
<rect class="mask" x="176" y="50" width="48" height="14" rx="2"/>
<text class="lbl" x="180" y="60">SUBMITS</text>)

  defp render(source, design), do: Diagrams.render(source, "test", design, @glossary)

  defp refused(source, design) do
    assert {:error, reasons} = render(source, design)
    Enum.join(reasons, "\n")
  end

  describe "the skin" do
    test "is ehos_design's tokens, light over the stylesheet's dark root" do
      css = File.read!(Path.join(:code.priv_dir(:ehos_design), "css/colors_and_type.css"))

      light = Diagrams.tokens(css, :light)
      dark = Diagrams.tokens(css, :dark)

      assert light["canvas"] == "#F0EEE9"
      assert dark["canvas"] == "#0B0B0C"
      # var(--lime) and var(--lime-deep) are resolved, since an SVG holds no stylesheet of theirs.
      assert light["accent-ink"] == "#4A7314"
      assert dark["accent-ink"] == "#D0FF6D"
      assert light["sans"] =~ "Albert Sans"
    end
  end

  describe "a source that holds nothing refused" do
    test "is written as an accessible SVG in both themes", %{design: design} do
      assert {:ok, svg} = render(source(@part <> "\n" <> @connector), design)

      assert svg =~ ~s(role="img" aria-labelledby="test-title test-desc")
      assert svg =~ ~s(<title id="test-title">A part</title>)
      assert svg =~ ~s(<desc id="test-desc">One part.</desc>)
      assert svg =~ "@media (prefers-color-scheme: dark){#test{"
      assert svg =~ "Do not edit"
      assert render(source(@part <> "\n" <> @connector), design) == {:ok, svg}
    end

    test "embeds only the faces its text uses, and loads nothing", %{design: design} do
      assert {:ok, svg} = render(source(@part), design)

      # The name is Albert Sans at 500 and nothing else is text.
      assert [_one] = Regex.scan(~r/@font-face/, svg)
      assert svg =~ "font-family:&quot;Albert Sans&quot;;font-weight:500"
      refute svg =~ "JetBrains Mono&quot;;font-weight"

      urls = Regex.scan(~r/(?:https?:|url\()([^)"\s]*)/, svg, capture: :all_but_first)

      assert Enum.all?(urls, fn [url] ->
               url == "//www.w3.org/2000/svg" or url =~ ~r/^data:font\/woff2;base64,/
             end)
    end

    test "has its text and its header escaped", %{design: design} do
      text =
        ~s(<text class="keyt" x="40" y="160">A &quot;quote&quot;, a &lt;tag&gt; and ]]&gt;</text>)

      header = [title: ~s(Say "this" & <that> ]]>)]

      assert {:ok, svg} = render(source(@part <> "\n" <> text, header), design)

      assert svg =~ "Say &quot;this&quot; &amp; &lt;that&gt; ]]&gt;"
      assert svg =~ "A &quot;quote&quot;, a &lt;tag&gt; and ]]&gt;"
      # What is written parses back.
      body = svg |> String.split("\n", parts: 3) |> List.last()
      assert {_doc, []} = :xmerl_scan.string(:binary.bin_to_list(body), quiet: true)
    end

    test "keeps text beside a tspan in its order", %{design: design} do
      text =
        ~s(<text class="keyt" x="40" y="160">Before <tspan class="sub">inside</tspan> after</text>)

      assert {:ok, svg} = render(source(@part <> "\n" <> text), design)
      assert svg =~ ~s(>Before <tspan class="sub">inside</tspan> after</text>)
    end
  end

  describe "a source is refused before it is parsed" do
    test "with a DTD that would read a file from the machine", %{design: design} do
      source =
        ~s(<!-- title: t -->\n<!-- desc: d -->\n<!DOCTYPE svg [<!ENTITY secret SYSTEM "file:///etc/passwd">]>\n) <>
          ~s(<svg viewBox="0 0 10 10" xmlns="http://www.w3.org/2000/svg"><text class="keyt" x="1" y="1">&secret;</text></svg>)

      assert refused(source, design) =~ "a DOCTYPE"
    end

    test "with an entity, a processing instruction, or another encoding", %{design: design} do
      assert refused(source(~s(<!ENTITY x "y">)), design) =~ "an ENTITY"

      assert refused(
               ~s(<?xml-stylesheet href="https://example.com/x.css"?>\n) <> source(""),
               design
             ) =~ "a processing instruction"

      assert refused(~s(<?xml version="1.0" encoding="UTF-16"?>\n) <> source(""), design) =~
               "an encoding other than UTF-8"
    end

    test "when it is not UTF-8, or starts with a byte-order mark", %{design: design} do
      utf16 = :unicode.characters_to_binary(source(@part), :utf8, {:utf16, :little})

      assert refused(utf16, design) =~ "not UTF-8"
      assert refused(<<0xFF, 0xFE>> <> utf16, design) =~ "not UTF-8"
      assert refused(<<0xC3, 0x28>> <> source(@part), design) =~ "not UTF-8"
      assert refused(<<0xEF, 0xBB, 0xBF>> <> source(@part), design) =~ "a byte-order mark"
    end

    test "when its header has no title or description", %{design: design} do
      assert refused(source(@part, title: ""), design) =~ "no title in its header"
    end
  end

  describe "a parsed source is refused" do
    test "for an element that runs or loads something", %{design: design} do
      for body <- [
            ~s{<script>alert(1)</script>},
            ~s(<foreignObject width="10" height="10"/>),
            ~s(<a href="#x"/>),
            ~s(<image href="https://example.com/x.png"/>),
            ~s(<style>rect{fill:red}</style>),
            ~s(<animate/>)
          ] do
        assert refused(source(@part <> "\n" <> body), design) =~ "the element"
      end
    end

    test "for an attribute that runs, styles or points outside the file", %{design: design} do
      assert refused(
               source(~s{<rect class="n-back" onclick="x()" x="1" y="1" width="1" height="1"/>}),
               design
             ) =~
               "the attribute onclick"

      assert refused(
               source(
                 ~s{<rect class="n-back" style="fill:red" x="1" y="1" width="1" height="1"/>}
               ),
               design
             ) =~
               "the attribute style"

      assert refused(
               source(~s(<rect class="n-back" fill="red" x="1" y="1" width="1" height="1"/>)),
               design
             ) =~
               "the attribute fill"

      assert refused(source(~s(<use xlink:href="https://example.com/x.svg#a"/>)), design) =~
               "the reference"

      assert refused(source(~s(<use href="other.svg#a"/>)), design) =~ "the reference"

      assert refused(
               source(
                 ~s{<line class="arr" x1="1" y1="1" x2="9" y2="1" marker-end="url(https://x/y#a)"/>}
               ),
               design
             ) =~
               "the reference"
    end

    test "for a class the skin does not have, or an id another diagram could share", %{
      design: design
    } do
      assert refused(source(~s(<rect class="red" x="1" y="1" width="1" height="1"/>)), design) =~
               "the class red"

      assert refused(
               source(~s(<rect class="n-back" id="arrow" x="1" y="1" width="1" height="1"/>)),
               design
             ) =~
               "the id arrow"
    end

    test "for a connector that is not orthogonal", %{design: design} do
      assert refused(source(~s(<line class="arr" x1="1" y1="1" x2="9" y2="9"/>)), design) =~
               "not orthogonal"

      assert refused(source(~s(<path class="arr" d="M 1,1 L 9,9"/>)), design) =~ "not orthogonal"

      assert {:ok, _svg} =
               render(source(~s(<path class="arr" d="M 1,1 H 92 Q 100,1 100,9 V 40"/>)), design)
    end

    test "for a label with no mask, and for a part drawn over a mask", %{design: design} do
      unmasked = ~s(<text class="lbl" x="180" y="60">SUBMITS</text>)

      assert refused(source(@part <> "\n" <> unmasked), design) =~
               "a label with no mask under it: SUBMITS"

      covered = ~s(<rect class="mask" x="40" y="40" width="48" height="14" rx="2"/>\n) <> @part
      assert refused(source(covered), design) =~ "a part drawn over a label's mask"
    end

    test "for more parts or connectors than the budget, the legend aside", %{design: design} do
      parts =
        Enum.map_join(0..9, "\n", fn i ->
          ~s(<rect class="n-back" x="#{i * 30}" y="1" width="20" height="20"/>)
        end)

      assert refused(source(parts), design) =~ "10 parts, more than 9"

      assert {:ok, _svg} =
               render(source(~s(<g class="legend">#{parts}</g>)), design)

      connectors =
        Enum.map_join(0..12, "\n", fn i ->
          ~s(<line class="arr" x1="1" y1="#{i}" x2="9" y2="#{i}"/>)
        end)

      assert refused(source(connectors), design) =~ "13 connectors, more than 12"
    end

    test "for a name outside the glossary, and for binding alone", %{design: design} do
      other = ~s(<text class="name" x="1" y="1">Message broker</text>)
      assert refused(source(other), design) =~ "the name Message broker"
      assert refused(source(@part, words: "application, widget"), design) =~ "the word widget"

      alone = ~s(<text class="keyt" x="1" y="1">identity · bindings · grants</text>)
      assert refused(source(alone), design) =~ ~s("binding" alone)

      qualified = ~s(<text class="keyt" x="1" y="1">resource bindings and role bindings</text>)
      assert {:ok, _svg} = render(source(qualified), design)
    end

    test "for XML that does not parse", %{design: design} do
      assert refused(source("<rect"), design) =~ "XML that does not parse"
    end
  end

  describe "the pages" do
    @describetag :tmp_dir

    test "say which image is missing, which output is unlinked, and where Mermaid is", %{
      tmp_dir: dir
    } do
      out = Path.join(dir, "img")
      File.mkdir_p!(out)
      File.write!(Path.join(out, "linked.svg"), "")
      File.write!(Path.join(out, "unlinked.svg"), "")

      page = Path.join(dir, "page.txt")

      File.write!(
        page,
        "![a](img/linked.svg)\n![b](img/missing.svg)\n\n```mermaid\nflowchart LR\n```\n"
      )

      problems = Diagrams.page_problems([page], out)

      assert Enum.any?(problems, &(&1 =~ "missing.svg, which does not exist"))
      assert Enum.any?(problems, &(&1 =~ "unlinked.svg is linked from no page"))
      assert Enum.any?(problems, &(&1 =~ "holds a Mermaid block"))

      refute Enum.any?(
               problems,
               &(&1 =~ "linked.svg is linked from no page" and not (&1 =~ "unlinked"))
             )
    end

    test "of this repository hold nothing wrong" do
      assert Diagrams.page_problems(Diagrams.pages(), Diagrams.outputs()) == []
    end

    test "read the glossary's words from the top page" do
      words = Diagrams.glossary()

      assert "governance plane" in words
      assert "role binding" in words
      assert "ehos.yaml" in words
    end
  end
end
