defmodule EhosWeb.Duration do
  @moduledoc """
  Says a length of time as the console and the API write it in a sentence: "1 second", "31
  seconds" (#1419).
  """

  @doc "`seconds` as words: the singular for 1, the plural for any other number."
  @spec seconds(non_neg_integer()) :: String.t()
  def seconds(1), do: "1 second"
  def seconds(seconds), do: "#{seconds} seconds"
end
