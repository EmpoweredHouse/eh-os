defmodule Ehos.ApplicationHealthTest do
  # Changes the endpoint's configuration, which the whole suite reads.
  use ExUnit.Case, async: false

  @moduletag evidence: "D-26"

  setup do
    endpoint = Application.fetch_env!(:ehos, EhosWeb.Endpoint)
    on_exit(fn -> Application.put_env(:ehos, EhosWeb.Endpoint, endpoint) end)
    %{endpoint: endpoint}
  end

  defp health_listener?(children), do: Enum.any?(children, &match?({Bandit, _}, &1))

  test "the probes listen when the endpoint serves", %{endpoint: endpoint} do
    Application.put_env(:ehos, EhosWeb.Endpoint, Keyword.put(endpoint, :server, true))

    children = Ehos.Application.children(:governance)

    assert {Bandit, opts} = Enum.find(children, &match?({Bandit, _}, &1))
    assert opts[:plug] == EhosWeb.Health
    assert opts[:port] == 4001
  end

  test "a node whose endpoint serves nothing does not take the probes' port", %{
    endpoint: endpoint
  } do
    Application.put_env(:ehos, EhosWeb.Endpoint, Keyword.put(endpoint, :server, false))

    refute health_listener?(Ehos.Application.children(:governance))
  end
end
