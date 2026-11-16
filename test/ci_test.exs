defmodule Ehos.CITest do
  # D-74: CI skips the code jobs for a pull request of prose alone, and a page under docs/ that the
  # code reads is not prose. The workflow lists those pages by hand; this keeps the list whole.
  # D-107: every document under docs/, which the architecture's checks read, starts Check alone.
  # Only those checks may lean on that: a page anything else reads must be in `read_by_tests`, or
  # `docs/**` would hide it from the jobs after Check.
  use ExUnit.Case, async: true

  @workflow ".github/workflows/ci.yml"
  @architecture_checks ~w(tools/ehos_dev/lib/ehos/dev/diagrams.ex
                          tools/ehos_dev/lib/ehos/dev/maturity.ex
                          tools/ehos_dev/lib/mix/tasks/ehos.gen.diagrams.ex
                          tools/ehos_dev/test/ehos/dev/diagrams_test.exs
                          tools/ehos_dev/test/ehos/dev/maturity_test.exs
                          tools/ehos_dev/test/mix/tasks/ehos.gen.diagrams_test.exs)

  test "every page under docs/ that the code or its tests read is code to CI's filter" do
    {checks, code} = Enum.split_with(sources(), &(&1 in @architecture_checks))

    assert read_pages(code) != []
    assert unlisted(read_pages(code), listed_globs(~w(read_by_tests))) == []
    assert checks |> Enum.sort() |> Enum.uniq() == Enum.sort(@architecture_checks)
  end

  defp unlisted(pages, globs),
    do: Enum.reject(pages, fn page -> Enum.any?(globs, &Regex.match?(&1, page)) end)

  test "the architecture's files start the Check job, and not the jobs after it" do
    %{"jobs" => jobs} = YamlElixir.read_from_file!(@workflow)

    assert jobs["check"]["if"] =~ "needs.changes.outputs.architecture == 'true'"

    for job <- ~w(conformance image cluster),
        do: refute(jobs[job]["if"] =~ "outputs.architecture")
  end

  # D-176: a pull request that touches what Cluster installs or runs waits for Cluster, and its
  # merge starts Cluster on main. The filter, the push that starts it and the rule a person reads
  # name one list.
  test "the paths a pull request waits for Cluster on are the paths whose merge starts Cluster on main" do
    %{"on" => %{"push" => %{"paths" => on_main}}} =
      YamlElixir.read_from_file!(".github/workflows/cluster-on-main.yml")

    contributing = File.read!("CONTRIBUTING.md")

    assert Enum.sort(filter_paths(~w(cluster))) == Enum.sort(on_main)
    assert Enum.reject(on_main, &(contributing =~ "`#{String.trim_trailing(&1, "**")}`")) == []
  end

  # D-176: `main` requires the commit status `Cluster gate`. A job of that name would pass the
  # requirement on its own, and a gate that needed Cluster would hold every change of code.
  test "the Cluster gate is a status that opens without Cluster and closes with its result" do
    %{"jobs" => jobs} = YamlElixir.read_from_file!(@workflow)

    assert jobs["cluster-gate-opens"]["needs"] == "changes"
    assert jobs["cluster-gate-closes"]["needs"] == ~w(changes cluster-gate-opens cluster)

    assert steps_run(jobs["cluster-gate-opens"]) =~
             ~s(if [[ "$FILTER" == success && "$TOUCHES" == false ]]; then\n  state=success)

    for clause <- [
          "needs.cluster.result != 'skipped'",
          "needs.changes.result != 'success' || needs.changes.outputs.cluster == 'true'"
        ],
        do: assert(jobs["cluster-gate-closes"]["if"] =~ clause)

    for job <- ~w(cluster-gate-opens cluster-gate-closes),
        do: assert(jobs[job]["if"] =~ "github.base_ref == 'main'")

    for job <- ~w(cluster-gate-opens cluster-gate-closes),
        do: assert(steps_run(jobs[job]) =~ "context='Cluster gate'")

    assert job_names() |> Enum.filter(&(&1 == "Cluster gate")) == []
  end

  # D-183: ExUnit's --slowest-modules and --slowest turn on --trace, which drops every test's
  # timeout and runs one module at a time.
  test "every cluster test run reports its slowest modules and keeps its timeouts" do
    %{"jobs" => %{"cluster" => %{"steps" => steps}}} = YamlElixir.read_from_file!(@workflow)

    runs =
      for %{"run" => run} <- steps, run =~ "mix test", do: run

    assert length(runs) == 2

    for run <- runs do
      assert run =~ "--formatter ExUnit.CLIFormatter --formatter Ehos.ModuleTimes"
      refute run =~ ~r/--slowest|--trace/
    end
  end

  defp steps_run(%{"steps" => steps}), do: Enum.map_join(steps, "\n", &Map.get(&1, "run", ""))

  defp job_names do
    for file <- Path.wildcard(".github/workflows/*.{yml,yaml}"),
        {_id, job} <- YamlElixir.read_from_file!(file)["jobs"],
        do: job["name"]
  end

  # The patterns in `read_by_tests`, `architecture` and `cluster`, each a plain path or one brace
  # pattern of two or more: picomatch expands no brace without a comma, and with
  # `predicate-quantifier: every` a file must match each pattern of a filter, so a filter holds one.
  defp listed_globs(names), do: names |> filter_paths() |> Enum.map(&glob/1)

  defp filter_paths(names) do
    %{"jobs" => %{"changes" => %{"steps" => [%{"with" => %{"filters" => filters}}]}}} =
      YamlElixir.read_from_file!(@workflow)

    filters = YamlElixir.read_from_string!(filters)

    for name <- names,
        pattern <- Map.fetch!(filters, name),
        path <- expand(pattern),
        do: path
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

  # Every docs/ path a string literal in the code starts with, the developer tools' (D-159)
  # included and the applications under test/apps aside. A path built at run time,
  # Path.join("docs", ...), is not seen: write it whole.
  defp sources do
    ["mix.exs", "tools/ehos_dev/mix.exs"]
    |> Enum.concat(Path.wildcard("{lib,test,config,priv}/**/*.{ex,exs,heex}"))
    |> Enum.concat(Path.wildcard("tools/ehos_dev/{lib,test}/**/*.{ex,exs}"))
    |> Enum.reject(&String.starts_with?(&1, "test/apps/"))
  end

  defp read_pages(files) do
    files
    |> Enum.flat_map(&Regex.scan(~r/"(docs\/[^"\s]+)/, File.read!(&1), capture: :all_but_first))
    |> List.flatten()
    |> Enum.uniq()
    |> Enum.sort()
  end
end
