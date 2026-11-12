defmodule Ehos.RateLimits do
  @moduledoc """
  The rate limiter as a test sees it (D-160): `stub_hits/1` answers the keys a test names, counts
  every other key with the real counter, and tells the test of each call, so the test asserts
  which keys were counted, with which limit, and which were not.
  """

  @doc """
  Stubs `Ehos.RateLimitMock.hit/4`: a key in `answers` gets its answer, any other is counted by
  `Ehos.RateLimitImpl`. The test's process receives `{:hit, key, window_ms, limit, increment}` for
  each call made from it or from a process that may use its mocks (`$callers`, `allow/3`); a call
  from any other process reaches no stub of this test, so a `refute_received` says nothing of it.
  """
  @spec stub_hits(%{String.t() => {:allow | :deny, non_neg_integer()}}) :: :ok
  def stub_hits(answers \\ %{}) do
    test = self()

    Hammox.stub(Ehos.RateLimitMock, :hit, fn key, window_ms, limit, increment ->
      send(test, {:hit, key, window_ms, limit, increment})

      case Map.fetch(answers, key) do
        {:ok, answer} -> answer
        :error -> Ehos.RateLimitImpl.hit(key, window_ms, limit, increment)
      end
    end)

    :ok
  end

  @doc """
  Counts 60 refusals against `key` in the real counter, so the next refusal counted against it is
  past the bound `Ehos.Audit.recordable?/1` sets and is not recorded (D-145).
  """
  @spec past_the_bound!(String.t()) :: :ok
  def past_the_bound!(key) do
    for _n <- 1..60, do: {:allow, _count} = Ehos.RateLimitImpl.hit(key, 60_000, 60, 1)
    :ok
  end
end
