defmodule Ehos.TextTest do
  use ExUnit.Case, async: true

  alias Ehos.Text

  doctest Ehos.Text

  # D-220: what a person reading text may not see, shown as its code where text is shown.
  describe "hidden?/1 and show_hidden/2" do
    test "find nothing in text a person sees whole: an emoji's selector, a tab, a line feed" do
      for text <- ["Wydaj ❤\uFE0F", "a\tb\nc", "Zażółć 漢字"],
          do: refute(Text.hidden?(text), inspect(text))
    end

    test "find a control, format, private-use, unassigned or blank character" do
      for text <- [
            "a\u0000",
            "a\u202Eb",
            "a\uE000",
            "a\u0378",
            "main\uFE00",
            "\u3164name",
            "a\u115Fb",
            "a\u034Fb",
            "a\u{E0100}"
          ],
          do: assert(Text.hidden?(text), inspect(text))
    end

    test "find U+FE0F at the start, after a space or after another, where it draws nothing" do
      for text <- ["\uFE0Fa", "a \uFE0F", "❤\uFE0F\uFE0F"],
          do: assert(Text.hidden?(text), inspect(text))
    end

    test "show each such character as its code, and the rest as it is" do
      shown = &("<U+" <> Integer.to_string(&1, 16) <> ">")

      assert Text.show_hidden("❤\uFE0F\uFE0F a\u202Eb\tc \uFE0F", shown) ==
               "❤\uFE0F<U+FE0F> a<U+202E>b\tc <U+FE0F>"
    end
  end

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
