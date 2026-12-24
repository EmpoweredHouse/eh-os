defmodule Ehos.Accounts.SecondFactor.CoseKey do
  @moduledoc """
  The public key of a passkey, in its COSE form, as `wax_` reads it (D-257): a map of integer
  labels to integers and binaries. It is kept as CBOR, the form an authenticator gives it in, with
  each binary as a byte string, and read back with the CBOR decoder that `wax_` uses, each byte
  string as a binary again.
  """

  use Ecto.Type

  @impl true
  def type, do: :binary

  @impl true
  def cast(%{} = key), do: {:ok, key}
  def cast(_other), do: :error

  @impl true
  def dump(%{} = key), do: {:ok, key |> Map.new(&as_bytes/1) |> CBOR.encode()}
  def dump(_other), do: :error

  @impl true
  def load(binary) when is_binary(binary) do
    case CBOR.decode(binary) do
      {:ok, %{} = key, ""} -> {:ok, Map.new(key, &as_binary/1)}
      _other -> :error
    end
  end

  def load(_other), do: :error

  # A binary that is valid UTF-8 would otherwise be written as a text string.
  defp as_bytes({label, value}) when is_binary(value),
    do: {label, %CBOR.Tag{tag: :bytes, value: value}}

  defp as_bytes(entry), do: entry

  defp as_binary({label, %CBOR.Tag{tag: :bytes, value: value}}), do: {label, value}
  defp as_binary(entry), do: entry
end
