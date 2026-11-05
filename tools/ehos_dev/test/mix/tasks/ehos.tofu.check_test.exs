defmodule Mix.Tasks.Ehos.Tofu.CheckTest do
  # Runs the real OpenTofu over the repository's modules, as `mix check` does, so it must not run
  # beside tests that replace the Mix shell.
  use ExUnit.Case, async: false

  alias Ehos.Dev.Tofu
  alias Mix.Tasks.Ehos.Tofu.Check

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  test "prints one line per check" do
    # Whether OpenTofu is installed depends on the machine; the checks themselves are covered by
    # Ehos.Dev.TofuTest.
    try do
      Check.run([])
    rescue
      error in Mix.Error -> assert error.message =~ "OpenTofu checks failed"
    end

    lines = collect_shell_output()

    assert length(lines) == 1 + length(Tofu.root_modules(Ehos.Dev.path("deploy/tofu")))
    assert Enum.all?(lines, &String.contains?(&1, ["ok ", "fail "]))
  end

  defp collect_shell_output(acc \\ []) do
    receive do
      {:mix_shell, _kind, [line]} -> collect_shell_output([line | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end
end
