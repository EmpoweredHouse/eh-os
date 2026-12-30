defmodule Ehos.RoleTest do
  use ExUnit.Case, async: true

  alias Ehos.Role

  doctest Role

  @moduletag evidence: "D-26"

  describe "from_env/2" do
    test "reads each role by name, in any environment" do
      for env <- [:dev, :test, :prod] do
        assert Role.from_env("governance", env) == :governance
        assert Role.from_env("operator", env) == :operator
        assert Role.from_env("keeper", env) == :keeper
        assert Role.from_env("gateway", env) == :gateway
        assert Role.from_env("relay", env) == :relay
        assert Role.from_env("bus-proxy", env) == :bus_proxy
        assert Role.from_env("mcp", env) == :mcp
        assert Role.from_env("ei", env) == :ei
      end
    end

    test "defaults to the governance role outside production" do
      assert Role.from_env(nil, :dev) == :governance
      assert Role.from_env(nil, :test) == :governance
    end

    test "refuses to guess a role in production, whether the variable is unset or empty" do
      for value <- [nil, ""] do
        assert_raise ArgumentError,
                     ~r/must be set in production to one of: bus-proxy, ei, gateway, governance, keeper, mcp, operator, relay/,
                     fn -> Role.from_env(value, :prod) end
      end
    end

    test "treats an empty value as unset outside production" do
      assert Role.from_env("", :dev) == :governance
    end

    test "refuses an unknown role and names the accepted ones" do
      assert_raise ArgumentError,
                   ~r/one of: bus-proxy, ei, gateway, governance, keeper, mcp, operator, relay; got "both"/,
                   fn ->
                     Role.from_env("both", :dev)
                   end
    end
  end
end
