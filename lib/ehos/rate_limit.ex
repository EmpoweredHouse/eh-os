defmodule Ehos.RateLimit do
  @moduledoc """
  Counts calls in fixed windows, in ETS on each governance node and each data gateway pod
  (Hammer). A limit is checked where it applies, with `hit/4`, and is a constant of the code that
  applies it; a node that restarts forgets its counts, and two nodes count apart, so a limit
  bounds the work one caller makes a node do, not an exact rate.

  Each key's window starts at its first call, not on the clock's minute: calls made close
  together count together, and callers' windows do not all open again at the same instant.

  A behaviour, so a test of a limited call says the limiter refuses it rather than calling past
  the limit (`Ehos.RateLimitMock`, D-160). The implementation is `Ehos.RateLimitImpl`, chosen at
  compile time with `config :ehos, Ehos.RateLimit, impl: …`.
  """

  use Boundary,
    exports: [Counter]

  @doc """
  Counts `increment` calls under `key` in its window of `window_ms`, and answers whether they are
  within `limit`: `{:allow, count}` with the count so far, or `{:deny, retry_after_ms}` with how
  long until the window ends. A refused hit is counted too.
  """
  @callback hit(
              key :: String.t(),
              window_ms :: pos_integer(),
              limit :: pos_integer(),
              increment :: pos_integer()
            ) :: {:allow, non_neg_integer()} | {:deny, non_neg_integer()}

  @doc "How many calls `key` has counted in its window of `window_ms`, without counting one."
  @callback get(key :: String.t(), window_ms :: pos_integer()) :: non_neg_integer()

  @doc """
  Takes back one call `hit/4` counted under `key` in its window, for a call that turned out not to
  count, such as a correct password: it was counted before it was checked, so that calls made at
  the same time could not pass the limit together. A count is never taken below 0. A call given
  back after its window ended may take the count from the key's next window, if one has opened,
  so the calls that end one window can raise the next one's allowance by as many, once: the burst
  a fixed window already allows at its edge.
  """
  @callback give_back(key :: String.t()) :: :ok

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.RateLimitImpl do
  @moduledoc "Counts in `Ehos.RateLimit.Counter`, Hammer's per-key fixed window in ETS."

  @behaviour Ehos.RateLimit

  alias Ehos.RateLimit.Counter

  @impl true
  def hit(key, window_ms, limit, increment), do: Counter.hit(key, window_ms, limit, increment)

  @impl true
  def get(key, window_ms), do: Counter.get(key, window_ms)

  @impl true
  def give_back(key), do: Counter.give_back(key)
end
