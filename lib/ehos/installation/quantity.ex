defmodule Ehos.Installation.Quantity do
  @moduledoc """
  A Kubernetes quantity, such as `299373016n` CPU or `4752292Ki` of memory, as a whole number of
  millicores or of bytes.

  The grammar is Kubernetes' own (`k8s.io/apimachinery/pkg/api/resource`): a decimal number, then
  a binary suffix (`Ki` … `Ei`), a decimal one (`n`, `u`, `m`, `k`, `M` … `E`), or an exponent
  (`e3`, `E-2`). No Hex package parses it, and the grammar is a few lines, so it is written here.
  The arithmetic is `Decimal`'s, so `100m` and `0.1` are the same and nothing is lost to floats
  before the one rounding at the end.
  """

  @binary %{
    "Ki" => 10,
    "Mi" => 20,
    "Gi" => 30,
    "Ti" => 40,
    "Pi" => 50,
    "Ei" => 60
  }

  @decimal %{
    "n" => -9,
    "u" => -6,
    "m" => -3,
    "" => 0,
    "k" => 3,
    "M" => 6,
    "G" => 9,
    "T" => 12,
    "P" => 15,
    "E" => 18
  }

  # Kubernetes bounds a quantity's text at far less; anything longer is not one.
  @max_length 64

  @pattern ~r/\A([+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+))(?:([eE][+-]?[0-9]{1,3})|(Ki|Mi|Gi|Ti|Pi|Ei|[numkMGTPE])?)\z/

  @doc """
  The quantity in CPU millicores, rounded half up: `"2"` is 2000, `"299373016n"` is 299.

      iex> Ehos.Installation.Quantity.millicores("250m")
      {:ok, 250}
  """
  @spec millicores(term()) :: {:ok, integer()} | :error
  def millicores(text), do: scaled(text, 3)

  @doc """
  The quantity in bytes, rounded half up: `"4Gi"` is 4294967296, `"1k"` is 1000.

      iex> Ehos.Installation.Quantity.bytes("512Mi")
      {:ok, 536870912}
  """
  @spec bytes(term()) :: {:ok, integer()} | :error
  def bytes(text), do: scaled(text, 0)

  @doc "The quantity as an integer: a pod count, `\"20\"`."
  @spec count(term()) :: {:ok, integer()} | :error
  def count(text), do: scaled(text, 0)

  defp scaled(text, power) when is_binary(text) and byte_size(text) <= @max_length do
    case Regex.run(@pattern, text) do
      [_all, number | suffix] -> {:ok, number |> Decimal.new() |> scale(suffix, power)}
      nil -> :error
    end
  end

  defp scaled(_text, _power), do: :error

  defp scale(number, suffix, power) do
    number
    |> multiply(suffix)
    |> Decimal.mult(Decimal.new(1, 1, power))
    |> Decimal.round(0, :half_up)
    |> Decimal.to_integer()
  end

  # `run/2` leaves out a trailing group that matched nothing, so no suffix is `[]`.
  defp multiply(number, []), do: number
  defp multiply(number, [""]), do: number

  defp multiply(number, ["", suffix]) when is_map_key(@binary, suffix),
    do: Decimal.mult(number, Integer.pow(2, @binary[suffix]))

  defp multiply(number, ["", suffix]),
    do: Decimal.mult(number, Decimal.new(1, 1, @decimal[suffix]))

  defp multiply(number, [<<_e, exponent::binary>>]),
    do: Decimal.mult(number, Decimal.new(1, 1, String.to_integer(exponent)))
end
