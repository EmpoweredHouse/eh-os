defmodule Ehos.Dev.PublicSuffixesTest do
  use ExUnit.Case, async: true

  alias Ehos.Dev.PublicSuffixes

  doctest PublicSuffixes

  describe "rules/1" do
    test "reads each line's first word, and leaves out comments and blank lines" do
      text = "// ===BEGIN ICANN DOMAINS===\n\nuk\nco.uk // a trailing note\n  \n*.kawasaki.jp\n"
      assert PublicSuffixes.rules(text) == ["uk", "co.uk", "*.kawasaki.jp"]
    end

    test "writes a Unicode label as its A-label, in a wildcard and an exception too" do
      assert PublicSuffixes.rules("*.公司.cn\n!aéroport.ci\n") ==
               ["*.xn--55qx5d.cn", "!xn--aroport-bya.ci"]
    end
  end

  describe "update/1" do
    @describetag :tmp_dir

    setup %{tmp_dir: tmp_dir} do
      File.mkdir_p!(Path.join(tmp_dir, Path.dirname(PublicSuffixes.file_path())))
      :ok
    end

    test "writes the chart's copy from the published list", %{tmp_dir: tmp_dir} do
      Req.Test.stub(__MODULE__, &Req.Test.text(&1, "// ICANN\nco.uk\n*.ck\n"))

      assert {:ok, path} = update(tmp_dir)
      assert path == Path.join(tmp_dir, PublicSuffixes.file_path())

      assert File.read!(path) ==
               PublicSuffixes.file("co.uk\n*.ck\n", ~D[2026-11-05])
    end

    test "writes nothing when the list does not answer", %{tmp_dir: tmp_dir} do
      Req.Test.stub(__MODULE__, &Plug.Conn.send_resp(&1, 404, "gone"))

      assert update(tmp_dir) == {:error, "#{PublicSuffixes.url()} answered 404"}
      refute File.exists?(Path.join(tmp_dir, PublicSuffixes.file_path()))
    end

    test "says the list could not be reached", %{tmp_dir: tmp_dir} do
      # A reason Req does not retry, so the test does not wait out its backoff.
      Req.Test.stub(__MODULE__, &Req.Test.transport_error(&1, :nxdomain))

      assert update(tmp_dir) ==
               {:error, "#{PublicSuffixes.url()} could not be reached: non-existing domain"}
    end

    defp update(root) do
      PublicSuffixes.update(
        root: root,
        today: ~D[2026-11-05],
        req_options: [plug: {Req.Test, __MODULE__}]
      )
    end
  end

  # The chart reads it line by line: a header of comments, then rules a domain can be compared
  # with as they are.
  test "the chart's copy holds rules in the form the chart compares a domain with" do
    [_header | _rules] =
      lines =
      Ehos.Dev.path(PublicSuffixes.file_path()) |> File.read!() |> String.split("\n", trim: true)

    {header, rules} = Enum.split_while(lines, &String.starts_with?(&1, "#"))

    assert length(header) == 4
    assert "co.uk" in rules and "github.io" in rules

    assert Enum.all?(rules, &(&1 =~ ~r/\A!?(\*\.)?[a-z0-9-]+(\.[a-z0-9-]+)*\z/)),
           "a rule is not an A-label"
  end
end
