defmodule Ehos.Dev.CommandRunner.System do
  @moduledoc """
  The `Ehos.Dev.CommandRunner` that runs programs on this machine with `System.cmd/3`.
  """

  @behaviour Ehos.Dev.CommandRunner

  @impl true
  def run(program, args), do: cmd(program, args, [])

  @impl true
  def run_in(dir, program, args), do: cmd(program, args, cd: dir)

  @impl true
  def run_env(program, args, env), do: cmd(program, args, env: env)

  # Running programs is this module's purpose. Callers are EHOS's own Mix tasks, which pass fixed
  # program names and directories; nothing here is reachable from a request.
  # sobelow_skip ["CI.System"]
  defp cmd(program, args, opts) do
    case System.find_executable(program) do
      nil -> {:error, :not_found}
      path -> System.cmd(path, args, [stderr_to_stdout: true] ++ opts)
    end
  end
end
