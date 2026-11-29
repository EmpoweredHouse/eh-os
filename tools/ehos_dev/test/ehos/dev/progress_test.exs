defmodule Ehos.Dev.ProgressTest do
  use ExUnit.Case, async: true

  alias Ehos.Dev.Progress

  doctest Progress

  describe "line/1" do
    test "gives a wait its whole minutes once one has passed" do
      assert Progress.line({:waiting, "Waiting for EHOS", 59_999}) ==
               [:cyan, "==> ", :reset, "Waiting for EHOS"]

      assert Progress.line({:waiting, "Waiting for EHOS", 61_000}) ==
               [:cyan, "==> ", :reset, "Waiting for EHOS", " (1 min)"]
    end

    test "puts a warning's explanation under its head, indented" do
      assert Progress.line({:warning, "The cluster is older", nil}) ==
               [:yellow, "! ", :reset, "The cluster is older"]

      assert Progress.line({:warning, "The cluster is older", "Upgrade k3s.\nThen run up."}) ==
               [
                 :yellow,
                 "! ",
                 :reset,
                 "The cluster is older",
                 "\n",
                 "  Upgrade k3s.\n  Then run up."
               ]
    end

    test "dims what another program printed, indented under its name" do
      assert Progress.line({:tool_output, "helm", "Release ehos upgraded.\nRevision 2\n"}) ==
               [:faint, "helm", " printed:\n", "  Release ehos upgraded.\n  Revision 2", :reset]
    end
  end
end
