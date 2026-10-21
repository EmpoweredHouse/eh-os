defmodule EhosWeb.GraphBundleTest do
  # D-123, #799: the graph canvas's code is fetched only by a page that draws with it. The console's
  # bundle is an ES module split into chunks, and its hook imports the package on a canvas's first
  # mount; a static import would put the package back into every page's script.
  use ExUnit.Case, async: true

  @moduletag evidence: "D-123"

  @root Path.expand("../..", __DIR__)
  @app_js Path.join(@root, "assets/js/app.js")
  @layout Path.join(@root, "lib/ehos_web/components/layouts/root.html.heex")
  @package "eh_os_contract_graph/priv/static/eh_os_contract_graph.esm.js"

  test "the console's script imports the graph package only when a canvas mounts" do
    js = File.read!(@app_js)

    assert js =~ ~s|import("../../deps/eh_os_contract_graph/packages/#{@package}")|
    refute js =~ ~r/^import .*#{Regex.escape(@package)}/m
    assert js =~ ~r/hooks:\s*\{[^}]*EhOsContractGraph/
  end

  test "the bundle is built in chunks, and loaded as a module" do
    args = Application.fetch_env!(:esbuild, :ehos)[:args]

    assert "--splitting" in args
    assert "--format=esm" in args
    assert File.read!(@layout) =~ ~s|type="module" src={~p"/assets/js/app.js"}|
  end
end
