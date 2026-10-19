defmodule Ehos.GraphSchemaTest do
  # D-123: EHOS keeps its own copy of eh-os-contract's graph.v1 format and drops what the copy does
  # not know, so the copy must be the one the drawing package it pins was built against. That
  # package does not carry the schema; the engine's package beside it, at the same commit, does.
  # The dependency is a sparse checkout of eh-os-contract, which still holds the whole commit (#691).
  use ExUnit.Case, async: true

  @copy "priv/schemas/graph.v1.json"
  @upstream "packages/eh_os_contract/priv/schema/graph.v1.json"

  test "the copy of graph.v1.json is the schema of the commit eh_os_contract_graph is pinned to" do
    # Read as test/ehos/dev/pins_test.exs reads its pin: mix.lock is plain text.
    [_, pinned] =
      Regex.run(
        ~r/"eh_os_contract_graph": \{:git, "https:\/\/github\.com\/EmpoweredHouse\/eh-os-contract\.git", "([0-9a-f]{40})"/,
        File.read!("mix.lock")
      )

    checkout = Mix.Project.deps_paths()[:eh_os_contract_graph]

    assert checkout |> git!(["rev-parse", "HEAD"]) |> String.trim() == pinned,
           "deps/eh_os_contract_graph is not at the commit mix.lock pins; run mix deps.get"

    assert File.read!(@copy) == git!(checkout, ["show", "#{pinned}:#{@upstream}"]),
           "#{@copy} differs from #{@upstream} at #{pinned}; copy it again from there"
  end

  test "the copy names the version EHOS reads" do
    schema = @copy |> File.read!() |> Jason.decode!()

    assert schema["$id"] == "urn:eh-os-contract:schema:graph.v1"
  end

  # Only stdout is compared with the copy, so a warning of git's on stderr cannot change it; git
  # prints why it failed there, to the test's output.
  defp git!(dir, args) do
    case System.cmd("git", ["-C", dir | args]) do
      {out, 0} -> out
      {_out, status} -> flunk("git #{Enum.join(args, " ")} in #{dir} exited #{status}")
    end
  end
end
