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

  # A row of the table, however its cells are padded. A line that names a route of /api/v1 but
  # does not read as a row fails the test rather than being skipped. The method `*` is the last
  # route, which matches any method.
  @row ~r/\A\|\s*(GET|POST|PUT|PATCH|DELETE|\*)\s*\|\s*(\/api\/v1\S*)\s*\|\s*(.+?)\s*\|\s*\z/

  defp lines, do: @page |> File.read!() |> String.split("\n")

  defp rows do
    for line <- lines(),
        [_, method, path, command] <- [Regex.run(@row, line)],
        do: {{method, path}, command}
  end

  test "every line that names a route of /api/v1 in a cell reads as a row" do
    unread =
      for line <- lines(),
          String.starts_with?(line, "|"),
          line =~ ~r/\|\s*\/api\/v1/,
          not Regex.match?(@row, line),
          do: line

    assert unread == [], "lines of #{@page} that do not read as a row: #{inspect(unread)}"
  end

  test "every route of /api/v1 has a row, and every row is a route" do
    routes = MapSet.new(router_routes())
    documented = rows() |> Enum.map(&elem(&1, 0)) |> MapSet.new()
    missing = routes |> MapSet.difference(documented) |> Enum.sort()
    stale = documented |> MapSet.difference(routes) |> Enum.sort()

    assert missing == [],
           "routes of /api/v1 with no row in #{@page} (name the ehosctl command, or the issue): " <>
             inspect(missing)

    assert stale == [], "rows in #{@page} for routes the router does not have: #{inspect(stale)}"
  end

  test "a route has one row" do
    keys = Enum.map(rows(), &elem(&1, 0))
    assert keys -- Enum.uniq(keys) == []
  end

  test "a row names a command, an issue that will add one, or why none" do
    for {{method, path}, command} <- rows() do
      named? =
        cond do
          String.starts_with?(command, "None:") -> command =~ ~r/\ANone:\s*\S/
          command =~ ~r/\AEmpoweredHouse\/ehos-tools#\d+\b/ -> true
          true -> command =~ ~r/`ehosctl[ `]/
        end

      assert named?, "#{method} #{path} names no ehosctl command, issue, or reason: #{command}"
    end
  end
end
