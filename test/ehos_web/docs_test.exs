defmodule EhosWeb.DocsTest do
  # The console's links to the documentation: a release's own tag, and every page they name there.
  use ExUnit.Case, async: true

  doctest EhosWeb.Docs

  @pages Path.wildcard("lib/ehos_web/**/*.{ex,heex}")

  test "a release links to its tag, whatever commit it was built from" do
    sha = String.duplicate("a1", 20)
    assert EhosWeb.Docs.url("manifest.md", "0.11.0", sha) =~ "/blob/v0.11.0/docs/"
  end

  test "a commit that is not a SHA names nothing, and links to main" do
    for commit <- ["HEAD", "unknown", "abc", String.duplicate("a", 41)] do
      assert EhosWeb.Docs.url("manifest.md", "0.12.0-dev", commit) =~ "/blob/main/docs/"
    end
  end

  test "a version that is not a release's links to its commit, or to main" do
    assert EhosWeb.Docs.url("manifest.md", "0.12.0+build.7", nil) =~ "/blob/main/docs/"
    assert EhosWeb.Docs.url("manifest.md", "not a version", "") =~ "/blob/main/docs/"
    assert EhosWeb.Docs.url("manifest.md", "0.12.0+build.7", "abc1234") =~ "/blob/abc1234/docs/"
  end

  test "every page of the documentation the console links to is there" do
    linked =
      for page <- @pages,
          [_, path] <- Regex.scan(~r/<\.docs_link[^>]*\bpath="([^"]+)"/s, File.read!(page)),
          uniq: true,
          do: path

    assert length(linked) > 10, "found too few links: the pattern no longer matches the pages"

    missing = Enum.reject(linked, &File.regular?(Path.join("docs", &1)))

    assert missing == [],
           "the console links to documentation that is not there: #{inspect(missing)}"
  end
end
