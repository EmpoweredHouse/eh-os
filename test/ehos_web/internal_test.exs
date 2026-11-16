defmodule EhosWeb.InternalTest do
  use ExUnit.Case, async: true

  alias EhosWeb.Internal

  @given %{
    "port" => 4444,
    "directory" => "/etc/ehos/internal-tls",
    "audience" => "ehos-governance-internal",
    "account" => "system:serviceaccount:ehos-system:ehos-gateway"
  }

  test "reads the chart's internal listener, its pool and its bound defaulted" do
    assert Internal.from_env!(%{"EHOS_INTERNAL_LISTENER" => JSON.encode!(@given)}) == %{
             port: 4444,
             directory: "/etc/ehos/internal-tls",
             audience: "ehos-governance-internal",
             account: "system:serviceaccount:ehos-system:ehos-gateway",
             pool_size: 3,
             connections: 32
           }

    assert Internal.from_env!(%{}) == nil
    assert Internal.from_env!(%{"EHOS_INTERNAL_LISTENER" => ""}) == nil
  end

  test "refuses settings it cannot read, so the governance plane does not start on them" do
    for value <- [
          "[]",
          JSON.encode!(Map.delete(@given, "account")),
          JSON.encode!(Map.put(@given, "poolSize", 0)),
          JSON.encode!(Map.put(@given, "connections", "many"))
        ] do
      assert_raise ArgumentError, fn ->
        Internal.from_env!(%{"EHOS_INTERNAL_LISTENER" => value})
      end
    end
  end

  test "starts nothing without settings, and a pool, the tokens, the certificate and the listener with them" do
    assert Internal.children(nil) == []

    settings = Internal.from_env!(%{"EHOS_INTERNAL_LISTENER" => JSON.encode!(@given)})
    children = Internal.children(settings)

    assert length(children) == 4

    options = Internal.listener_options(settings)
    assert options[:scheme] == :https
    assert options[:port] == 4444
    assert options[:thousand_island_options][:num_connections] == 32
    assert options[:thousand_island_options][:transport_options][:versions] == [:"tlsv1.3"]

    assert {EhosWeb.Internal.Router, router} = options[:plug]
    assert router[:repo] == Ehos.DataAccess.GatewayPool
    assert router[:account] == "system:serviceaccount:ehos-system:ehos-gateway"
  end
end
