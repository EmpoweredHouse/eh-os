defmodule Ehos.SignInScopesTest do
  use ExUnit.Case, async: true

  alias Ehos.SignIn
  alias Ehos.SignIn.Client

  @moduletag evidence: "D-214"

  doctest Ehos.SignIn

  test "an assistant asks for read, and for write only beside read" do
    assert SignIn.assistant_scopes("ehos.mcp.read") == {:ok, ["ehos.mcp.read"]}

    assert SignIn.assistant_scopes(["ehos.mcp.write", "ehos.mcp.read"]) ==
             {:ok, ["ehos.mcp.read", "ehos.mcp.write"]}

    assert SignIn.assistant_scopes("openid email") == {:ok, ["ehos.mcp.read"]}
    assert SignIn.assistant_scopes(["ehos.mcp.write", "openid"]) == :error
  end

  test "an assistant's sign-in keeps its mcp scopes, any other client's only those of D-80" do
    granted = ["openid", "email", "ehos.mcp.read", "ehos.mcp.write"]

    assert SignIn.client_scopes(Client.inspector(), granted) == [
             "ehos.mcp.read",
             "ehos.mcp.write"
           ]

    assert SignIn.client_scopes(Client.inspector(), "ehos.mcp.read") == ["ehos.mcp.read"]
    assert SignIn.client_scopes(Client.terminal(), granted) == ["openid", "email"]
  end
end
