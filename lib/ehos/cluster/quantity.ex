defmodule Ehos.Cluster.Quantity do
  @moduledoc """
  A Kubernetes quantity, such as `299373016n` CPU or `4752292Ki` of memory, as a whole number of
  millicores or of bytes.

  The grammar is Kubernetes' own (`k8s.io/apimachinery/pkg/api/resource`): a decimal number, then
  a binary suffix (`Ki` … `Ei`), a decimal one (`n`, `u`, `m`, `k`, `M` … `E`), or an exponent
  (`e3`, `E-2`). No Hex package parses it, and the grammar is a few lines, so it is written here.
  The arithmetic is `Decimal`'s, so `100m` and `0.1` are the same and nothing is lost to floats
  before the one rounding at the end.

  What the API server sends is trusted no further than its grammar: at most 19 digits before the
  point and 9 after it, an exponent of two digits, and a result Kubernetes itself could hold, a
  signed 64-bit integer. Anything else is `:error`, so one odd value cannot fail a reading or make
  a number no page can print.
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

  # Kubernetes keeps a quantity in an int64 of its smallest unit.
  @max_integer Integer.pow(2, 63) - 1

  # 19 digits and 9 more after the point stay under the 34 `Decimal.new/1` parses.
  @pattern ~r/\A([+-]?(?:[0-9]{1,19}(?:\.[0-9]{0,9})?|\.[0-9]{1,9}))(?:([eE][+-]?[0-9]{1,2})|(Ki|Mi|Gi|Ti|Pi|Ei|[numkMGTPE])?)\z/

  @doc """
  The quantity in CPU millicores, rounded half up, or as `rounding` says (`:floor`, `:ceiling`):
  `"2"` is 2000, `"299373016n"` is 299.

      iex> Ehos.Cluster.Quantity.millicores("250m")
      {:ok, 250}
  """
  @spec millicores(term(), Decimal.rounding()) :: {:ok, integer()} | :error
  def millicores(text, rounding \\ :half_up), do: scaled(text, 3, rounding)

  @doc """
  The quantity in bytes, rounded half up, or as `rounding` says: `"4Gi"` is 4294967296, `"1k"` is
  1000.

      iex> Ehos.Cluster.Quantity.bytes("512Mi")
      {:ok, 536870912}
  """
  @spec bytes(term(), Decimal.rounding()) :: {:ok, integer()} | :error
  def bytes(text, rounding \\ :half_up), do: scaled(text, 0, rounding)

  @doc """
  The quantity exactly, in its base unit, cores, bytes or a count, as a `Decimal`: what Kubernetes
  stores, for comparing one bound with another where rounding to a whole unit would let a value a
  fraction above a bound through (#1021). Taken only where `millicores/1` takes it.

      iex> Ehos.Cluster.Quantity.exact("2.0004")
      {:ok, Decimal.new("2.0004")}
  """
  @spec exact(term()) :: {:ok, Decimal.t()} | :error
  def exact(text) do
    with {:ok, number} <- parsed(text),
         {:ok, _millicores} <- number |> scale(3, :half_up) |> bounded() do
      {:ok, Decimal.normalize(number)}
    end
  end

  @doc "The quantity as an integer: a pod count, `\"20\"`, rounded as `rounding` says."
  @spec count(term(), Decimal.rounding()) :: {:ok, integer()} | :error
  def count(text, rounding \\ :half_up), do: scaled(text, 0, rounding)

  defp scaled(text, power, rounding) do
    with {:ok, number} <- parsed(text), do: number |> scale(power, rounding) |> bounded()
  end

  # The number the text says, in its base unit, before any rounding.
  defp parsed(text) when is_binary(text) and byte_size(text) <= @max_length do
    case Regex.run(@pattern, text) do
      [_all, number | suffix] -> {:ok, number |> Decimal.new() |> multiply(suffix)}
      nil -> :error
    end
  end

  defp parsed(_text), do: :error

  defp bounded(amount) when is_integer(amount) and abs(amount) <= @max_integer, do: {:ok, amount}
  defp bounded(_amount), do: :error

  # Decimal 3.2 raises where rounding needs more digits than its context's precision keeps, which
  # 3.1 answered with a number past the bound: either way, no quantity Kubernetes holds.
  defp scale(number, power, rounding) do
    number
    |> Decimal.mult(Decimal.new(1, 1, power))
    |> Decimal.round(0, rounding)
    |> Decimal.to_integer()
  rescue
    Decimal.Error -> :error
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
