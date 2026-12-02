defmodule Mix.Tasks.Ehos.DoctorTest do
  # Runs the task against the real machine, so it must not run concurrently with tests that
  # replace the Mix shell.
  use ExUnit.Case, async: false

  alias Mix.Tasks.Ehos.Doctor

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  test "prints one line per check" do
    # Whether each check passes depends on the machine, so only the reporting is asserted here;
    # the checks themselves are covered by Ehos.Dev.DoctorTest.
    try do
      Doctor.run([])
    rescue
      error in Mix.Error -> assert error.message =~ "checks failed"
    end

    lines = collect_shell_output()

    tools =
      "docker erlang elixir kubectl k3d helm kubeconform helm-docs opentofu nodejs changie"
      |> String.split()

    assert length(lines) == length(tools)
    assert Enum.all?(lines, &String.contains?(&1, ["ok ", "fail "]))
  end

  defp collect_shell_output(acc \\ []) do
    receive do
      {:mix_shell, level, [line]} when level in [:info, :error] ->
        collect_shell_output([line | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end
end
