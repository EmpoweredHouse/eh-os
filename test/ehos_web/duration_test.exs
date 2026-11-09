defmodule EhosWeb.DurationTest do
  use ExUnit.Case, async: true

  alias EhosWeb.Duration

  test "says 1 second in the singular and any other number of seconds in the plural" do
    assert Duration.seconds(1) == "1 second"
    assert Duration.seconds(0) == "0 seconds"
    assert Duration.seconds(40) == "40 seconds"
  end
end
