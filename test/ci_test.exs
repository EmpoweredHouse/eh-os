defmodule Ehos.CITest do
  # D-74: CI skips the code jobs for a pull request of prose alone, and a page under docs/ that the
  # code reads is not prose. The workflow lists those pages by hand; this keeps the list whole.
  # D-107: the architecture's pages, diagrams and records are listed apart, and start Check alone.
  use ExUnit.Case, async: true

  @workflow ".github/workflows/ci.yml"

  test "every page under docs/ that the code or its tests read is code to CI's filter" do
    globs = listed_globs()

    assert read_pages() != []

    assert Enum.reject(read_pages(), fn page -> Enum.any?(globs, &Regex.match?(&1, page)) end) ==
             []
  end

  test "the architecture's files start the Check job, and not the jobs after it" do
    %{"jobs" => jobs} = YamlElixir.read_from_file!(@workflow)

    assert jobs["check"]["if"] =~ "needs.changes.outputs.architecture == 'true'"

    for job <- ~w(conformance image cluster),
        do: refute(jobs[job]["if"] =~ "outputs.architecture")
  end

  # The patterns in `read_by_tests` and `architecture`, each a plain path or one brace pattern of
  # two or more: picomatch expands no brace without a comma, and with `predicate-quantifier:
  # every` a file must match each pattern of a filter, so a filter holds one.
  defp listed_globs do
    %{"jobs" => %{"changes" => %{"steps" => [%{"with" => %{"filters" => filters}}]}}} =
      YamlElixir.read_from_file!(@workflow)

    filters = YamlElixir.read_from_string!(filters)

    for name <- ~w(read_by_tests architecture),
        pattern <- Map.fetch!(filters, name),
        path <- expand(pattern),
        do: glob(path)
  end

  defp expand(pattern) do
    case Regex.run(~r/^(.*)\{([^}]+,[^}]+)\}(.*)$/, pattern) do
      [_, before, names, rest] -> for name <- String.split(names, ","), do: before <> name <> rest
      nil -> [pattern]
    end
  end

  # `**` is any path below, `*` any name; a path the code names may be a directory the glob covers.
  defp glob(pattern) do
    body =
      pattern
      |> Regex.escape()
      |> String.replace("/\\*\\*", "(/.*)?")
      |> String.replace("\\*", "[^/]*")

    Regex.compile!("^" <> body <> "$")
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
