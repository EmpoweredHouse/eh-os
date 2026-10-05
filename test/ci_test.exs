defmodule Ehos.CITest do
  # D-74: CI skips the code jobs for a pull request of prose alone, and a page under docs/ that the
  # code reads is not prose. The workflow lists those pages by hand; this keeps the list whole.
  use ExUnit.Case, async: true

  @workflow ".github/workflows/ci.yml"

  test "every page under docs/ that the code or its tests read is code to CI's filter" do
    assert read_pages() != []
    assert read_pages() -- listed_pages() == []
  end

  # The pages named in `read_by_tests`, one brace pattern: docs/{ehos-yaml,manifest}.md.
  defp listed_pages do
    %{"jobs" => %{"changes" => %{"steps" => [%{"with" => %{"filters" => filters}}]}}} =
      YamlElixir.read_from_file!(@workflow)

    %{"read_by_tests" => [pattern]} = YamlElixir.read_from_string!(filters)
    [_, names] = Regex.run(~r/^docs\/\{([^}]+)\}\.md$/, pattern)
    for name <- String.split(names, ","), do: Path.join("docs", name <> ".md")
  end

  # Every docs/ path a string in lib/ or test/ starts with, the applications under test/apps aside.
  defp read_pages do
    (Path.wildcard("lib/**/*.ex") ++ Path.wildcard("test/**/*.exs"))
    |> Enum.reject(&String.starts_with?(&1, "test/apps/"))
    |> Enum.flat_map(&Regex.scan(~r/"(docs\/[^"\s]+)/, File.read!(&1), capture: :all_but_first))
    |> List.flatten()
    |> Enum.uniq()
    |> Enum.sort()
  end
end
