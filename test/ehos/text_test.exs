defmodule Ehos.TextTest do
  use ExUnit.Case, async: true

  alias Ehos.Text

  describe "cut/2" do
    test "leaves text of at most `max` code points as it is" do
      assert Text.cut("ąbc", 3) == "ąbc"
    end

    test "cuts longer text to `max` code points, the last of them an ellipsis" do
      assert Text.cut("abcdef", 4) == "abc…"
    end

    test "counts code points, not graphemes, so one grapheme cannot carry any length" do
      # "e" and 1000 combining acute accents are one grapheme of 1001 code points.
      text = "e" <> String.duplicate("́", 1000)

      assert text |> Text.cut(10) |> String.codepoints() |> length() == 10
    end
  end

  # D-220: one U+FE0F draws the character before it as an emoji; anywhere else it is unseen.
  describe "label_refusal/1" do
    test "accepts an emoji's selector right after a character, and no other" do
      assert Text.label_refusal("Wydaj \u2764\uFE0F") == nil
      assert Text.label_refusal("Krok 1\uFE0F\u20E3") == nil

      for label <- [
            "\uFE0FWydaj",
            "Wydaj \uFE0F",
            "Wydaj\u3000\uFE0F",
            "Wydaj \u2764\uFE0F\uFE0F",
            "Wy\uFE00daj"
          ] do
        assert Text.label_refusal(label) ==
                 "holds a control, format, separator or private-use character, or one a font " <>
                   "may draw as nothing, such as a line break, a direction mark or a variation " <>
                   "selector"
      end
    end
  end
end
