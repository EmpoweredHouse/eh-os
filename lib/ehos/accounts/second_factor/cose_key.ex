defmodule Ehos.Accounts.SecondFactor.CoseKey do
  @moduledoc """
  The public key of a passkey, in its COSE form, as `wax_` reads it (D-257): a map of integer
  labels to integers and binaries, kept as Erlang's external term format. Only EHOS writes it,
  from a registration it checked, and it is read back without making atoms.
  """

  use Ecto.Type

  @impl true
  def type, do: :binary

  @impl true
  def cast(%{} = key), do: {:ok, key}
  def cast(_other), do: :error

  @impl true
  def dump(%{} = key), do: {:ok, :erlang.term_to_binary(key)}
  def dump(_other), do: :error

  @impl true
  def load(binary) when is_binary(binary) do
    case :erlang.binary_to_term(binary, [:safe]) do
      %{} = key -> {:ok, key}
      _other -> :error
    end
  rescue
    ArgumentError -> :error
  end
end
