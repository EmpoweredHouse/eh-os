defmodule Ehos.BusProxy.Depth do
  @moduledoc """
  Tells whether a JSON text nests no deeper than a bound, without decoding it, so the bus proxy
  refuses a deeply nested body before it spends memory on it (D-206). The text is scanned for its
  brackets and braces, skipping what is inside its strings; a text that is not JSON is left to the
  decoder to refuse.
  """

  @doc """
  Whether `json` opens at most `max` arrays and objects inside one another.

      iex> Ehos.BusProxy.Depth.within?(~s({"a": [1, {"b": "[[["}]}), 3)
      true

      iex> Ehos.BusProxy.Depth.within?("[[[[]]]]", 3)
      false
  """
  @spec within?(binary(), non_neg_integer()) :: boolean()
  def within?(json, max), do: scan(json, 0, max)

  # One byte at a time, matched in place: the runtime keeps one match context for the whole scan.
  defp scan(<<>>, _depth, _max), do: true
  defp scan(<<"\"", rest::binary>>, depth, max), do: string(rest, depth, max)
  defp scan(<<open, _rest::binary>>, depth, max) when open in ~c"[{" and depth >= max, do: false

  defp scan(<<open, rest::binary>>, depth, max) when open in ~c"[{",
    do: scan(rest, depth + 1, max)

  defp scan(<<close, rest::binary>>, depth, max) when close in ~c"]}",
    do: scan(rest, max(depth - 1, 0), max)

  defp scan(<<_other, rest::binary>>, depth, max), do: scan(rest, depth, max)

  defp string(<<>>, _depth, _max), do: true
  defp string(<<"\\", _escaped, rest::binary>>, depth, max), do: string(rest, depth, max)
  defp string(<<"\"", rest::binary>>, depth, max), do: scan(rest, depth, max)
  defp string(<<_other, rest::binary>>, depth, max), do: string(rest, depth, max)
end
