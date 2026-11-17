defmodule Ehos.RateLimit.Counter do
  @moduledoc """
  Hammer's per-key fixed window in ETS, the process `Ehos.Application` starts on a governance node
  and `Ehos.Gateway` on a data gateway pod, and
  `Ehos.RateLimitImpl` counts in.
  """

  use Hammer, backend: :ets, algorithm: :fix_window_per_key
end
