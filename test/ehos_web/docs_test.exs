defmodule EhosWeb.DocsTest do
  # The console's links to the documentation: a release's own tag, and every page they name there.
  use ExUnit.Case, async: true

  doctest EhosWeb.Docs

  @pages Path.wildcard("lib/ehos_web/**/*.{ex,heex}")

  test "a version that does not parse links to main" do
    assert EhosWeb.Docs.url("manifest.md", "not a version") =~ "/blob/main/docs/manifest.md"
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
