defmodule EhosWeb.EhosctlRoutesTest do
  # Every route of EHOS's API names the `ehosctl` command that calls it, or the ehos-tools issue
  # that will add one (docs/ehosctl.md): a route added to the router without a row, or a row left
  # for a route that is gone, fails here, so keeping the console, the API and `ehosctl` in step is
  # decided in the pull request that changes the API (Stage 7, step 13, #358).
  use ExUnit.Case, async: true

  @moduletag evidence: "D-87"

  @page "docs/ehosctl.md"

  defp router_routes do
    for route <- Phoenix.Router.routes(EhosWeb.Router),
        route.path == "/api/v1" or String.starts_with?(route.path, "/api/v1/"),
        uniq: true,
        do: {route.verb |> Atom.to_string() |> String.upcase(), route.path}
  end

  defp rows do
    for line <- @page |> File.read!() |> String.split("\n"),
        [_, method, path, command] <-
          [Regex.run(~r/\A\| (GET|POST|PUT|PATCH|DELETE) \| (\/api\/v1\S*) \| (.+?) \|\z/, line)],
        do: {{method, path}, command}
  end

  test "every route of /api/v1 has a row, and every row is a route" do
    routes = MapSet.new(router_routes())
    documented = rows() |> Enum.map(&elem(&1, 0)) |> MapSet.new()

    assert MapSet.difference(routes, documented) == MapSet.new(),
           "routes of /api/v1 with no row in #{@page}: name the ehosctl command, or the issue"

    assert MapSet.difference(documented, routes) == MapSet.new(),
           "rows in #{@page} for routes the router does not have"
  end

  test "a route has one row" do
    keys = Enum.map(rows(), &elem(&1, 0))
    assert keys -- Enum.uniq(keys) == []
  end

  test "a row names a command, an issue that will add one, or why none" do
    for {{method, path}, command} <- rows() do
      assert command =~ ~r/`ehosctl[ `]/ or
               command =~ ~r/\AEmpoweredHouse\/ehos-tools#\d+\b/ or
               String.starts_with?(command, "None: "),
             "#{method} #{path} names no ehosctl command, issue, or reason: #{command}"
    end
  end
end
