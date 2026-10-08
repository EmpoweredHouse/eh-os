defmodule Ehos.RateLimit do
  @moduledoc """
  Counts calls in fixed windows, in ETS on each governance node (Hammer). A limit is checked where
  it applies, with `hit/3`; a node that restarts forgets its counts, and two nodes count apart, so
  a limit bounds the work one caller makes a node do, not an exact rate.
  """

  use Hammer, backend: :ets
end
