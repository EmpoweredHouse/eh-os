defmodule Ehos.Dev.McpInspector do
  @moduledoc """
  The MCP Inspector a developer runs to test what an application opens to AI assistants, as
  `mcp-inspector` (D-214): its version, the port its page listens on, and the address EHOS
  returns a sign-in to. docs/mcp-inspector.md tells a developer how to run it, and a test holds
  the page to these values; the Cluster test of the `mcp` role signs in as the Inspector does
  (test/cluster/mcp_test.exs).

  The version is exact. Move it by hand, after its advisories are read again, so the version a
  developer runs is the one checked. `npx` pins the Inspector alone, not the packages it uses.
  """

  @version "2.17.0"
  @port 6274
  @callback_path "/oauth/callback"

  @doc "The version of `@modelcontextprotocol/inspector` a developer runs."
  @spec version() :: String.t()
  def version, do: @version

  @doc "The package and its version, as `npx` names them."
  @spec package() :: String.t()
  def package, do: "@modelcontextprotocol/inspector@" <> @version

  @doc "The port of the Inspector's page on the developer's computer."
  @spec port() :: pos_integer()
  def port, do: @port

  @doc "The address EHOS returns the Inspector's sign-in to, on the developer's computer."
  @spec redirect_uri() :: String.t()
  def redirect_uri, do: "http://127.0.0.1:#{@port}#{@callback_path}"
end
