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
end
