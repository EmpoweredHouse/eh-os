defmodule Ehos.Mcp.RequestStateKey do
  @moduledoc """
  The key every replica of the `mcp` role shares to encrypt what a call carries over to the next
  (phantom_mcp's `Phantom.RequestState`): a command the person confirms carries the call itself
  (D-214). The chart mounts it as a file, made once and kept across upgrades.

  A behaviour, so the role's tests need no file (`Ehos.Mcp.RequestStateKeyMock`); the
  implementation is `Ehos.Mcp.RequestStateKeyImpl`, chosen at compile time with
  `config :ehos, Ehos.Mcp.RequestStateKey, impl: …` (D-160).
  """

  @doc "The key, at least 64 bytes."
  @callback read() :: binary()

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Mcp.RequestStateKeyImpl do
  @moduledoc "`Ehos.Mcp.RequestStateKey` from the file the role's settings name."

  @behaviour Ehos.Mcp.RequestStateKey

  alias Ehos.Mcp.Settings

  @impl true
  # The key's path is the chart's mount, from the release's configuration, never a request's.
  # sobelow_skip ["Traversal.FileModule"]
  def read do
    %Settings{request_state_key_file: file} =
      :ehos |> Application.fetch_env!(Ehos.Mcp) |> Keyword.fetch!(:settings)

    file |> File.read!() |> String.trim()
  end
end
