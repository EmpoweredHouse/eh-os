defmodule Ehos.RateLimitTest do
  use ExUnit.Case, async: true
  use Hammox.Protect, module: Ehos.RateLimitImpl, behaviour: Ehos.RateLimit

  alias Ehos.RateLimit.Counter

  # #418: a key's window starts at its first call, not on the clock's boundary, so calls made
  # together always count together. A refusal right after the first call waits nearly the whole
  # window; on the clock's boundaries it would wait whatever was left of the clock's hour.
  test "a key's window starts at its first call" do
    key = "test:#{System.unique_integer([:positive])}"
    hour = :timer.hours(1)

    assert hit(key, hour, 1, 1) == {:allow, 1}
    assert {:deny, retry_after_ms} = hit(key, hour, 1, 1)
    assert retry_after_ms > hour - :timer.seconds(1)
  end

  # #1385: a correct password gives back the attempt it held; the window keeps its end, and a
  # count never goes below 0, so giving back more than was counted grants nothing.
  test "a call given back is not counted, and the window keeps its end" do
    key = "test:#{System.unique_integer([:positive])}"
    hour = :timer.hours(1)

    assert hit(key, hour, 2, 1) == {:allow, 1}
    expires_at = Counter.expires_at(key, hour)
    assert give_back(key) == :ok
    assert give_back(key) == :ok
    assert {get(key, hour), Counter.expires_at(key, hour)} == {0, expires_at}

    assert [hit(key, hour, 2, 1), hit(key, hour, 2, 1)] == [{:allow, 1}, {:allow, 2}]
    assert {:deny, retry_after_ms} = hit(key, hour, 2, 1)
    assert retry_after_ms > hour - :timer.seconds(5)
  end

  test "a key never counted gives nothing back" do
    key = "test:#{System.unique_integer([:positive])}"

    assert {give_back(key), hit(key, :timer.hours(1), 1, 1)} == {:ok, {:allow, 1}}
  end
end
