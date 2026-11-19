defmodule Ehos.Domains.NameTest do
  # D-155: a mapped domain is kept as its IDNA A-label, as idna 8 maps it under UTS #46 (#1735).
  use ExUnit.Case, async: true

  alias Ehos.Domains.Name

  @moduletag evidence: "D-155"

  describe "normal/1" do
    # #1735: idna 8 applies the right-to-left rule to every label of a domain that has a
    # right-to-left label, so a label of digits, or one that starts with a digit, beside one is
    # not a domain name.
    test "refuses a label that breaks the right-to-left rule beside a right-to-left label" do
      for name <- [
            "1.שלום.client.example",
            "123.مرحبا.example",
            "1a.א.example",
            "א.1.example"
          ] do
        assert Name.normal(name) == {:error, :invalid}, name
      end
    end

    test "keeps a right-to-left label beside a label of letters" do
      assert Name.normal("a.שלום.client.example") == {:ok, "a.xn--9dbne9b.client.example"}
      assert Name.normal("abc.مرحبا.example") == {:ok, "abc.xn--mgbbop3h.example"}
    end

    # #1735: idna 8's UTS #46 maps symbols and emoji that IDNA2008 does not allow.
    test "refuses a label of a symbol or an emoji, in either form" do
      for name <- [
            "a≠b.client.example",
            "😀.client.example",
            "xn--e28h.client.example",
            "xn--ab-miv.client.example"
          ] do
        assert Name.normal(name) == {:error, :invalid}, name
      end
    end

    test "keeps a Unicode label as its A-label, in either form" do
      assert Name.normal("księgi.client.example") == {:ok, "xn--ksigi-l0a.client.example"}
      assert Name.normal("XN--KSIGI-L0A.client.example") == {:ok, "xn--ksigi-l0a.client.example"}
      assert Name.normal("straße.client.example") == {:ok, "xn--strae-oqa.client.example"}
    end

    test "refuses an A-label that is not one" do
      for name <- [
            "xn--abc-.client.example",
            "xn--.client.example",
            "xn--a.client.example",
            "xn--a-ecp.client.example",
            "xn--" <> String.duplicate("a", 70) <> ".client.example"
          ] do
        assert Name.normal(name) == {:error, :invalid}, name
      end
    end

    # EEF-CVE-2026-117678: idna before 8.0.0 decoded a long `xn--` label before it checked the
    # length, at a cost that grew faster than the label.
    test "refuses a long A-label at once" do
      name = "xn--" <> String.duplicate("a", 750) <> ".client.example"

      {microseconds, refused} = :timer.tc(fn -> Name.normal(name) end)

      assert refused == {:error, :invalid}
      assert microseconds < 1_000_000
    end
  end
end
