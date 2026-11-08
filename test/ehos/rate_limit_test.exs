defmodule Ehos.RateLimitTest do
  use ExUnit.Case, async: true
  use Hammox.Protect, module: Ehos.RateLimitImpl, behaviour: Ehos.RateLimit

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
end
