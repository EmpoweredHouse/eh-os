defmodule EhosWeb.DocsTest do
  # The console's links to the documentation: the commit that runs, and every page they name there.
  use ExUnit.Case, async: true

  doctest EhosWeb.Docs

  @pages Path.wildcard("lib/ehos_web/**/*.{ex,heex}")

  test "a build links to the commit it was built from" do
    sha = String.duplicate("a1", 20)

    assert EhosWeb.Docs.url("manifest.md", sha) ==
             "https://github.com/EmpoweredHouse/eh-os/blob/#{sha}/docs/manifest.md"
  end

  test "a commit that is not a SHA names nothing, and links to main" do
    for commit <- [nil, "", "HEAD", "unknown", "abc", String.duplicate("a", 41)] do
      assert EhosWeb.Docs.url("manifest.md", commit) ==
               "https://github.com/EmpoweredHouse/eh-os/blob/main/docs/manifest.md"
    end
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
