defmodule Ehos.RateLimit.Counter do
  @moduledoc """
  Hammer's per-key fixed window in ETS, the process `Ehos.Application` starts and
  `Ehos.RateLimitImpl` counts in.
  """

  use Hammer, backend: :ets, algorithm: :fix_window_per_key
end
