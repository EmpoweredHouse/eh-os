defmodule Ehos.ClusterTiersTest do
  # D-183: a cluster test module carries exactly one tier tag, which CI's Cluster shards select
  # with `--only`. A module with none would run in no shard, and one with two in two; a module the
  # threat model cites as a guard's proof stays in the core a pull request waits for.
  use ExUnit.Case, async: true

  @threat_model "docs/architecture/cross-cutting/threat-model.md"
  @cited ~r{((?<![\w/])|test/cluster/)(\w+_test\.exs)}
  @tiers ["cluster", "cluster_load", "cluster_failover", "cluster_full", "public_certificates"]

  test "every cluster test module carries exactly one tier tag" do
    untiered =
      for {file, tiers} <- tiers_by_file(), length(tiers) != 1, do: {file, tiers}

    assert tiers_by_file() != []
    assert untiered == []
  end

  test "every cluster test module the threat model cites is in the core" do
    tiers = Map.new(tiers_by_file())

    # A row names a module by its path, which must exist, or by its file alone, which counts when
    # test/cluster/ has it; a file under another directory, test/ehos/ say, is not one.
    cited =
      for [prefix, name] <- Regex.scan(@cited, File.read!(@threat_model), capture: :all_but_first),
          file = "test/cluster/#{name}",
          prefix != "" or Map.has_key?(tiers, file),
          uniq: true,
          do: file

    assert "test/cluster/keeper_test.exs" in cited
    assert for(file <- cited, tiers[file] != ["cluster"], do: file) == []
  end

  test "a run that names no tier runs no cluster test" do
    excluded = ExUnit.configuration()[:exclude]

    assert for(tier <- @tiers, String.to_existing_atom(tier) not in excluded, do: tier) == []
  end

  test "a tier is read from the case's option or the module's tag" do
    assert tiers("use Ehos.ClusterCase, async: true\n") == ["cluster"]
    assert tiers("use Ehos.ClusterCase, async: false, tier: :cluster_load\n") == ["cluster_load"]

    assert tiers("use ExUnit.Case, async: false\n  @moduletag :public_certificates\n") ==
             ["public_certificates"]

    assert tiers("use Ehos.ClusterCase,\n    async: false,\n    tier: :cluster_full\n") ==
             ["cluster_full"]

    assert tiers("use Ehos.ClusterCase, tier: @tier\n") == ["not a tier: @tier"]
    assert tiers("use ExUnit.Case\n") == []
  end

  defp tiers_by_file do
    for file <- Path.wildcard("test/cluster/*_test.exs"), do: {file, tiers(File.read!(file))}
  end

  defp tiers(source) do
    # The formatter puts options that do not fit on lines of their own, each but the last
    # ending in a comma.
    from_case =
      case Regex.run(~r/^\s*use Ehos\.ClusterCase\b((?:[^\n]*,[ \t]*\n)*[^\n]*)$/m, source) do
        [_, opts] -> [case_tier(opts)]
        nil -> []
      end

    from_tags =
      for [tag] <- Regex.scan(~r/^\s*@moduletag :(\w+)\s*$/m, source, capture: :all_but_first),
          tag in @tiers,
          do: [tag]

    List.flatten(from_case ++ from_tags)
  end

  # A tier given as anything but an atom literal cannot be read here, and so is no tier.
  defp case_tier(opts) do
    case Regex.run(~r/tier: (\S+?)\s*(?:,|$)/, opts, capture: :all_but_first) do
      nil -> "cluster"
      [":" <> tier] -> tier
      [other] -> "not a tier: #{other}"
    end
  end
end
