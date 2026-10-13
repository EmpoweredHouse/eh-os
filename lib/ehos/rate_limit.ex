defmodule Ehos.RateLimit do
  @moduledoc """
  Counts calls in fixed windows, in ETS on each governance node (Hammer). A limit is checked where
  it applies, with `hit/3`; a node that restarts forgets its counts, and two nodes count apart, so
  a limit bounds the work one caller makes a node do, not an exact rate.

  Each key's window starts at its first call, not on the clock's minute (#418): calls made close
  together count together, and callers' windows do not all open again at the same instant.
  """

  use Hammer, backend: :ets, algorithm: :fix_window_per_key
end
