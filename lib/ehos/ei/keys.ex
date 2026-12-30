defmodule Ehos.Ei.Keys do
  @moduledoc """
  The two keys every replica of the `ei` role shares: the pseudonym key, from which each
  recipient's pseudonyms are derived (`Ehos.Ei.Pseudonyms`), and the cursor key, which seals the
  cursors the role gives. The chart mounts each as a file, made once and kept across upgrades; the
  role reads and checks both once, as it starts (`load/2`), and keeps them for `pseudonym/0` and
  `cursor/0`.

  A behaviour, so the role's tests need no file (`Ehos.Ei.KeysMock`); the implementation is
  `Ehos.Ei.KeysImpl`, chosen at compile time with `config :ehos, Ehos.Ei.Keys, impl: …` (D-160).
  """

  @doc "The pseudonym key, at least 32 bytes, as `load/2` kept it."
  @callback pseudonym() :: binary()

  @doc "The cursor key, at least 32 bytes, as `load/2` kept it."
  @callback cursor() :: binary()

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])
  @min_bytes 32

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module

  @doc """
  Reads the pseudonym key from `pseudonym_file` and the cursor key from `cursor_file`, each without
  the space around it, and keeps them for `pseudonym/0` and `cursor/0`; or says why the role cannot
  start with them: a file does not read, a key is shorter than 32 bytes, or both files hold the
  same key, so that a key that leaks with a cursor would also give away the pseudonyms.
  """
  @spec load(Path.t(), Path.t()) :: :ok | {:error, String.t()}
  def load(pseudonym_file, cursor_file) do
    with {:ok, pseudonym} <- read("pseudonym key", pseudonym_file),
         {:ok, cursor} <- read("cursor key", cursor_file),
         :ok <- distinct(pseudonym, cursor) do
      :persistent_term.put(__MODULE__, %{pseudonym: pseudonym, cursor: cursor})
    end
  end

  # The key's path is the chart's mount, from the release's configuration, never a request's.
  # sobelow_skip ["Traversal.FileModule"]
  defp read(what, file) do
    case File.read(file) do
      {:ok, content} ->
        content |> String.trim() |> long_enough(what, file)

      {:error, reason} ->
        {:error, "the #{what} #{file} does not read: #{:file.format_error(reason)}"}
    end
  end

  defp long_enough(key, _what, _file) when byte_size(key) >= @min_bytes, do: {:ok, key}

  defp long_enough(_key, what, file),
    do: {:error, "the #{what} #{file} is shorter than #{@min_bytes} bytes"}

  defp distinct(same, same),
    do: {:error, "the pseudonym key and the cursor key are the same: give each a key of its own"}

  defp distinct(_pseudonym, _cursor), do: :ok
end

defmodule Ehos.Ei.KeysImpl do
  @moduledoc "`Ehos.Ei.Keys` as `Ehos.Ei.Keys.load/2` kept them."

  @behaviour Ehos.Ei.Keys

  @impl true
  def pseudonym, do: :persistent_term.get(Ehos.Ei.Keys).pseudonym

  @impl true
  def cursor, do: :persistent_term.get(Ehos.Ei.Keys).cursor
end
