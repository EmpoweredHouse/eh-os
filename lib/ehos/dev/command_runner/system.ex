defmodule Ehos.Dev.CommandRunner.System do
  @moduledoc """
  The `Ehos.Dev.CommandRunner` that runs programs on this machine with `System.cmd/3`.
  """

  @behaviour Ehos.Dev.CommandRunner

  @impl true
  def run(program, args) do
    case System.find_executable(program) do
      nil -> {:error, :not_found}
      path -> System.cmd(path, args, stderr_to_stdout: true)
    end
  end
end
