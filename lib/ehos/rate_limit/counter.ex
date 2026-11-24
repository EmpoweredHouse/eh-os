defmodule Ehos.RateLimit.Counter do
  @moduledoc """
  Hammer's per-key fixed window in ETS, the process `Ehos.Application` starts on a governance node
  and `Ehos.Gateway` on a data gateway pod, and
  `Ehos.RateLimitImpl` counts in.
  """

  use Hammer, backend: :ets, algorithm: :fix_window_per_key

  @doc """
  Takes one count back from `key`'s window, never below 0, and keeps the window's end. Hammer
  offers no decrement, so this updates the row its fixed window per key keeps in this module's
  table, `{key, count, expires_at}` in Hammer 7.5, in one atomic step; `Ehos.RateLimitTest`
  holds that shape; a key with no row gets an expired one,
  which the next hit replaces with a window of its own.
  """
  @spec give_back(String.t()) :: :ok
  def give_back(key) do
    _ = :ets.update_counter(__MODULE__, key, {2, -1, 0, 0}, {key, 0, 0})
    :ok
  end
end
