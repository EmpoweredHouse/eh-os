defmodule Ehos.Mcp.RequestStateKey do
  @moduledoc """
  The key every replica of the `mcp` role shares to encrypt what a call carries over to the next
  (phantom_mcp's `Phantom.RequestState`): a command the person confirms carries the call itself
  (D-214). The chart mounts it as a file, made once and kept across upgrades; the role reads and
  checks it once, as it starts (`load/1`), and keeps it for `read/0`.

  A behaviour, so the role's tests need no file (`Ehos.Mcp.RequestStateKeyMock`); the
  implementation is `Ehos.Mcp.RequestStateKeyImpl`, chosen at compile time with
  `config :ehos, Ehos.Mcp.RequestStateKey, impl: …` (D-160).
  """

  @doc "The key, at least 64 bytes, as `load/1` kept it."
  @callback read() :: binary()

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])
  @min_bytes 64

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module

  @doc """
  Reads the key from `file`, without the space around it, and keeps it for `read/0`; or says why
  the role cannot start with it: the file does not read, or the key is shorter than 64 bytes.
  """
  # The key's path is the chart's mount, from the release's configuration, never a request's.
  # sobelow_skip ["Traversal.FileModule"]
  @spec load(Path.t()) :: :ok | {:error, String.t()}
  def load(file) do
    case File.read(file) do
      {:ok, content} ->
        content |> String.trim() |> kept(file)

      {:error, reason} ->
        {:error, "the request-state key #{file} does not read: #{:file.format_error(reason)}"}
    end
  end

  defp kept(key, _file) when byte_size(key) >= @min_bytes,
    do: :persistent_term.put(__MODULE__, key)

  defp kept(_key, file),
    do: {:error, "the request-state key #{file} is shorter than #{@min_bytes} bytes"}
end

defmodule Ehos.Mcp.RequestStateKeyImpl do
  @moduledoc "`Ehos.Mcp.RequestStateKey` as `Ehos.Mcp.RequestStateKey.load/1` kept it."

  @behaviour Ehos.Mcp.RequestStateKey

  @impl true
  def read, do: :persistent_term.get(Ehos.Mcp.RequestStateKey)
end
