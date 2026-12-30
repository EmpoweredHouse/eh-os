defmodule Ehos.Dev.Parts do
  @moduledoc """
  Holds the architecture's summary pages to the parts EHOS runs as (D-258).

  Each role of EHOS's image is a part of its own, with its own reach and its own trust. A new role
  gets a page of its own with the change that adds it, and the summary pages were left behind. So
  every role that `Ehos.Role` accepts is named, in the words of the glossary, on each page that
  promises a reader the whole:

  - `docs/ARCHITECTURE.md`, what EHOS is made of;
  - `docs/architecture/cross-cutting/network.md`, what each part reaches;
  - `docs/architecture/cross-cutting/threat-model.md`, what crosses to it and what guards it;
  - `docs/architecture/authority/enforcement-points.md`, what it refuses.

  The check sees that a page names the part, not that what it says is true. The tools depend on
  nothing in EHOS, so the roles are read from the source of `Ehos.Role`. `mix ehos.gen.diagrams`
  runs the check.
  """

  @role_source "lib/ehos/role.ex"

  @pages ~w(docs/ARCHITECTURE.md
            docs/architecture/cross-cutting/network.md
            docs/architecture/cross-cutting/threat-model.md
            docs/architecture/authority/enforcement-points.md)

  # The value of EHOS_ROLE, and what a page calls the part.
  @names %{
    "governance" => "governance plane",
    "operator" => "operator",
    "keeper" => "keeper",
    "gateway" => "data gateway",
    "relay" => "data relay",
    "bus-proxy" => "bus proxy",
    "mcp" => "MCP server",
    "ei" => "role `ei`"
  }

  @doc """
  What is missing: a summary page of the checkout at `repo` that does not name a role, a role this
  module has no name for, or a source that no longer lists the roles as this module reads them.
  """
  @spec problems(Path.t()) :: [String.t()]
  def problems(repo \\ Ehos.Dev.path(".")) do
    case roles(repo) do
      {:ok, roles} -> Enum.flat_map(roles, &unnamed(&1)) ++ missing(roles, repo)
      {:error, reason} -> [reason]
    end
  end

  defp unnamed(role) when is_map_key(@names, role), do: []

  defp unnamed(role) do
    [
      "#{@role_source} has the role #{role}, which Ehos.Dev.Parts has no name for: " <>
        "add the word the glossary gives it"
    ]
  end

  defp missing(roles, repo) do
    for page <- @pages,
        text = prose(Path.join(repo, page)),
        role <- roles,
        name = @names[role],
        name != nil,
        not String.contains?(text, String.downcase(name)) do
      "#{page} does not name the #{name}, a role of EHOS's image (#{@role_source}): " <>
        "say there what the part does, reaches or refuses"
    end
  end

  # The page as a reader sees it: a link's address and a comment do not name a part, and
  # CloudNativePG's operator is not EHOS's.
  # The path is one of the pages above, in this checkout or a test's own.
  # sobelow_skip ["Traversal.FileModule"]
  defp prose(page) do
    page
    |> File.read!()
    |> String.replace(~r/<!--.*?-->/s, " ")
    |> String.replace(~r/\]\([^)]*\)/, "]")
    |> String.replace(~r/\s+/, " ")
    |> String.replace("CloudNativePG's operator", " ")
    |> String.downcase()
  end

  # The path is the one above, in this checkout or a test's own.
  # sobelow_skip ["Traversal.FileModule"]
  defp roles(repo) do
    with {:ok, source} <- File.read(Path.join(repo, @role_source)),
         {:ok, ast} <- Code.string_to_quoted(source),
         {_ast, [_ | _] = roles} <- Macro.prewalk(ast, [], &collect/2) do
      {:ok, Enum.sort(roles)}
    else
      _other -> {:error, "#{@role_source} has no @roles map whose keys are the roles' names"}
    end
  end

  defp collect({:@, _, [{:roles, _, [{:%{}, _, pairs}]}]} = node, found) do
    {node, for({role, _atom} when is_binary(role) <- pairs, do: role) ++ found}
  end

  defp collect(node, found), do: {node, found}
end
