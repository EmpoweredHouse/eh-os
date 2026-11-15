defmodule EhosWeb.ConsoleActionsTest do
  # P-4 for every action of the console (docs/TESTING.md, Stage 7; #371): each action the audit
  # record names is done through the API by a route of the router, or says why not, or names the
  # issue that adds its route (docs/ehosctl.md, "The console's actions"). An action added to
  # `Ehos.Audit` without a row, a row left for an action that is gone, or a route that is not the
  # router's fails here.
  use ExUnit.Case, async: true

  @moduletag evidence: "P-4"

  @page "docs/ehosctl.md"
  @section "## The console's actions"

  # A row: an action, then where the API does it.
  @row ~r/\A\|\s*([a-z0-9_]+(?:\.[a-z0-9_]+)+)\s*\|\s*(.+?)\s*\|\s*\z/
  @route ~r/`(GET|POST|PUT|PATCH|DELETE) (\/[^`\s]*)`/
  @issue ~r/\AEmpoweredHouse\/eh-os#\d+\b/

  defp section_lines do
    [_before, section] = @page |> File.read!() |> String.split(@section, parts: 2)
    section |> String.split("\n") |> Enum.take_while(&(not String.starts_with?(&1, "## ")))
  end

  defp rows do
    for line <- section_lines(),
        [_, action, cell] <- [Regex.run(@row, line)],
        do: {action, cell}
  end

  defp router_routes do
    for route <- Phoenix.Router.routes(EhosWeb.Router),
        into: MapSet.new(),
        do: {route.verb |> Atom.to_string() |> String.upcase(), route.path}
  end

  test "every line of the table's body reads as a row" do
    unread =
      for line <- section_lines(),
          String.starts_with?(line, "|"),
          not String.starts_with?(line, "| Action"),
          not String.starts_with?(line, "| ---"),
          not Regex.match?(@row, line),
          do: line

    assert unread == [],
           "lines of #{@page}'s table of actions that do not read as a row: " <>
             inspect(unread)
  end

  test "every action of the audit record has one row, and every row is an action" do
    actions = Ehos.Audit.actions() |> Map.keys() |> MapSet.new()
    named = rows() |> Enum.map(&elem(&1, 0))

    assert named -- Enum.uniq(named) == [], "actions with more than one row"

    missing = actions |> MapSet.difference(MapSet.new(named)) |> Enum.sort()
    stale = named |> MapSet.new() |> MapSet.difference(actions) |> Enum.sort()

    assert missing == [],
           "actions of Ehos.Audit with no row in #{@page} (name its route, why it has none, or " <>
             "the issue that adds one): #{inspect(missing)}"

    assert stale == [], "rows in #{@page} for actions Ehos.Audit does not name: #{inspect(stale)}"
  end

  test "a row names routes of the router, why there is none, or the issue that adds one" do
    routes = router_routes()

    for {action, cell} <- rows() do
      named = for [_, method, path] <- Regex.scan(@route, cell), do: {method, path}

      cond do
        named != [] ->
          unknown = Enum.reject(named, &MapSet.member?(routes, &1))

          assert unknown == [],
                 "#{action} names routes the router does not have: #{inspect(unknown)}"

        String.starts_with?(cell, "None:") ->
          assert String.trim(String.replace_prefix(cell, "None:", "")) != "",
                 "#{action} says none without why"

        true ->
          assert Regex.match?(@issue, cell),
                 "#{action}: a row names a route, says \"None:\" and why, or names an issue"
      end
    end
  end
end
