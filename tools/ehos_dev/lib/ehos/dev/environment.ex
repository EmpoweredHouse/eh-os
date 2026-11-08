defmodule Ehos.Dev.Environment do
  @moduledoc """
  The process environment, as a way out, read by the tasks whose tests say what it holds: the
  tokens, Oracle's credentials and `GITHUB_STEP_SUMMARY` of `mix ehos.server.check`, and the
  token of `mix ehos.ehosctl.fetch` (D-160, #1368). The tasks take it in their `run/2` options,
  defaulting to `Ehos.Dev.EnvironmentImpl`; a test gives `Ehos.Dev.EnvironmentMock` and expects
  each read, so it changes no variable that another test could see.
  """

  @doc "The value of the variable `name`, or `nil` when it is not set."
  @callback get(name :: String.t()) :: String.t() | nil
end

defmodule Ehos.Dev.EnvironmentImpl do
  @moduledoc "The environment of this operating system process."

  @behaviour Ehos.Dev.Environment

  @impl true
  def get(name), do: System.get_env(name)
end
