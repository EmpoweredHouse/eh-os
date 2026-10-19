defmodule Ehos.Mailer.ThemeTest do
  # D-122: the mail is styled from ehos_design's tokens (D-72), from a copy read when EHOS compiles.
  use ExUnit.Case, async: true

  alias Ehos.Mailer.Theme

  @moduletag evidence: "D-122"

  @root Path.expand("../../..", __DIR__)
  @package Path.join(@root, "deps/ehos_design/packages/ehos_design/priv/css/colors_and_type.css")
  @copy Path.join(@root, "priv/mail/colors_and_type.css")

  # Comparing the copy with the package's file makes a raised ehos_design fail here until the
  # mail's copy is replaced too, as the chart's copy does in EhosWeb.DesignSystemTest.
  test "the mail's copy of the tokens is the package's file" do
    assert File.read!(@copy) == File.read!(@package),
           "priv/mail/colors_and_type.css differs from ehos_design's tokens. Copy " <>
             "deps/ehos_design/packages/ehos_design/priv/css/colors_and_type.css over it."
  end

  test "git keeps the copy's bytes as they are, so the comparison holds on every checkout" do
    attributes = @root |> Path.join(".gitattributes") |> File.read!() |> String.split("\n")

    assert "priv/mail/colors_and_type.css -text" in attributes
  end

  test "the tokens are the package's light theme, with the brand's constants" do
    css = File.read!(@package)
    root = Theme.declarations(css, ":root")
    light = Theme.declarations(css, ~s([data-theme="light"]))
    tokens = Theme.tokens()

    assert tokens.canvas == light["canvas"]
    assert tokens.surface == light["surface-3"]
    assert tokens.text_primary == light["text-primary"]
    assert tokens.text_secondary == light["text-secondary"]
    assert tokens.text_tertiary == light["text-tertiary"]
    # Lime read as text deepens on the light theme; lime as a fill keeps its colour.
    assert light["accent-ink"] == "var(--lime-deep)"
    assert tokens.accent_ink == root["lime-deep"]
    assert tokens.lime == root["lime"]
    assert tokens.on_accent == root["on-accent"]
    assert tokens.sans == root["sans"]
    assert tokens.mono == root["mono"]
    assert tokens.radius_lg == root["radius-lg"]
  end

  test "every token is a value a mail program reads: no custom property and no transparency" do
    for {key, value} <- Theme.tokens() do
      refute value =~ "var(", "#{key} is #{value}"
      refute value =~ "rgba(", "#{key} is #{value}"
    end
  end

  test "a translucent hairline is laid over the canvas as the solid colour it shows" do
    assert solid_border("rgba(0, 0, 0, 0.5)", "#FFFFFF") == "#808080"
    assert solid_border("rgba(255, 255, 255, 0.25)", "#000000") == "#404040"
    assert Theme.tokens().border =~ ~r/^#[0-9A-F]{6}$/
  end

  # The border the theme makes of `border` over `canvas`, every other token it reads given plainly.
  defp solid_border(border, canvas) do
    plain =
      ~w(surface-3 text-primary text-secondary text-tertiary accent-ink lime on-accent sans mono
         h3-size h3-track h3-lh body-size body-track body-lh caption-size caption-lh eyebrow-size
         eyebrow-track record-size radius-sm radius-lg)
      |> Enum.map_join("\n", &"  --#{&1}: x;")

    css = """

    :root {
    #{plain}
      --canvas: #{canvas};
    }

    [data-theme="light"] {
      --border-soft: #{border};
    }
    """

    Theme.light(css).border
  end
end
