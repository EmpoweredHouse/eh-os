defmodule Ehos.CITest do
  # D-74: CI skips the code jobs for a pull request of prose alone, and a page under docs/ that the
  # code reads is not prose. The workflow lists those pages by hand; this keeps the list whole.
  use ExUnit.Case, async: true

  @workflow ".github/workflows/ci.yml"

  test "every page under docs/ that the code or its tests read is code to CI's filter" do
    assert read_pages() != []
    assert read_pages() -- listed_pages() == []
  end

  # The pages named in `read_by_tests`: plain paths, or a brace pattern of two or more,
  # docs/{ehos-yaml,manifest}.md. picomatch expands no brace without a comma.
  defp listed_pages do
    %{"jobs" => %{"changes" => %{"steps" => [%{"with" => %{"filters" => filters}}]}}} =
      YamlElixir.read_from_file!(@workflow)

    %{"read_by_tests" => patterns} = YamlElixir.read_from_string!(filters)

    Enum.flat_map(patterns, &expand/1)
  end

  defp expand(pattern) do
    case Regex.run(~r/^docs\/\{([^}]+,[^}]+)\}\.md$/, pattern) do
      [_, names] -> for name <- String.split(names, ","), do: Path.join("docs", name <> ".md")
      nil -> [pattern]
    end
  end

  # Every docs/ path a string literal in the code starts with, the applications under test/apps
  # aside. A path built at run time, Path.join("docs", ...), is not seen: write it whole.
  defp read_pages do
    ["mix.exs" | Path.wildcard("{lib,test,config,priv}/**/*.{ex,exs,heex}")]
    |> Enum.reject(&String.starts_with?(&1, "test/apps/"))
    |> Enum.flat_map(&Regex.scan(~r/"(docs\/[^"\s]+)/, File.read!(&1), capture: :all_but_first))
    |> List.flatten()
    |> Enum.uniq()
    |> Enum.sort()
  end
end
