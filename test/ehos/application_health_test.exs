defmodule Ehos.ApplicationHealthTest do
  use ExUnit.Case, async: true

  @moduletag evidence: "D-26"

  defp health_listener?(children), do: Enum.any?(children, &match?({Bandit, _}, &1))

  defp governance(server?, port),
    do: %{Ehos.Application.settings() | role: :governance, server?: server?, health_port: port}

  test "the probes listen when the endpoint serves" do
    children = Ehos.Application.children(governance(true, 4001))

    assert {Bandit, opts} = Enum.find(children, &match?({Bandit, _}, &1))
    assert opts[:plug] == EhosWeb.Health
    assert opts[:port] == 4001
  end

  test "a node whose endpoint serves nothing does not take the probes' port" do
    refute health_listener?(Ehos.Application.children(governance(false, nil)))

    # The test suite's own: its endpoint serves nothing, so it reads no port either.
    assert %{server?: false, health_port: nil} = Ehos.Application.settings()
  end
end
