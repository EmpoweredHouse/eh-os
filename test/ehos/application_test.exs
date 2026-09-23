defmodule Ehos.ApplicationTest do
  use ExUnit.Case, async: true

  alias Ehos.Application

  @moduletag evidence: "D-26"

  defp modules(children),
    do:
      Enum.map(children, fn
        {module, _} -> module
        module -> module
      end)

  describe "children/1" do
    test "the governance plane owns the database and the web endpoint, and no operator" do
      children = modules(Application.children(:governance))

      assert Ehos.Repo in children
      assert EhosWeb.Endpoint in children
      refute Ehos.Operator in children
    end

    test "the operator starts only its own tree: no database, no endpoint" do
      assert modules(Application.children(:operator)) == [Ehos.Operator]
    end
  end

  # The chart's terminationGracePeriodSeconds (30) covers its preStop pause (5) and this.
  test "on shutdown the endpoint drains open requests for 15 seconds, before the database stops" do
    http = Elixir.Application.fetch_env!(:ehos, EhosWeb.Endpoint)[:http]
    assert get_in(http, [:thousand_island_options, :shutdown_timeout]) == 15_000

    children = modules(Application.children(:governance))

    assert Enum.find_index(children, &(&1 == Ehos.Repo)) <
             Enum.find_index(children, &(&1 == EhosWeb.Endpoint))
  end

  test "the test suite runs the governance role" do
    assert Elixir.Application.fetch_env!(:ehos, :role) == :governance
  end
end
