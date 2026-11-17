defmodule Ehos.Gateway.HealthTest do
  use ExUnit.Case, async: true

  import Plug.Test

  alias Ehos.Gateway.Health

  test "answers the probes while the node runs, and nothing else" do
    for path <- ["/health/live", "/health/ready"] do
      assert %{status: 200} = Health.call(conn(:get, path), Health.init([]))
    end

    assert %{status: 404} = Health.call(conn(:get, "/"), Health.init([]))
  end
end
