defmodule Ehos.McpInspectorPageTest do
  # D-214: the version of the MCP Inspector a developer runs is the one checked, kept in one place
  # (Ehos.Dev.McpInspector), which the developer's page names and the Cluster test of the `mcp`
  # role signs in as (test/cluster/mcp_test.exs).
  use ExUnit.Case, async: true

  alias Ehos.Dev.McpInspector

  @moduletag evidence: "D-214"

  @page "docs/mcp-inspector.md"

  test "the developer's page runs the Inspector's version, on its port" do
    page = File.read!(@page)
    named = Regex.scan(~r/@modelcontextprotocol\/inspector@(\S+)/, page, capture: :all_but_first)

    assert [_one | _more] = named
    assert Enum.uniq(named) == [[McpInspector.version()]]
    assert page =~ "Use version #{McpInspector.version()} of the Inspector"
    assert page =~ "`http://127.0.0.1:#{McpInspector.port()}`"
  end
end
