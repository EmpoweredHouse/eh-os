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

  test "the test suite runs the governance role" do
    assert Elixir.Application.fetch_env!(:ehos, :role) == :governance
  end
end
