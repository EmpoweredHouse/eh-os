defmodule Ehos.Dev.PartsTest do
  use ExUnit.Case, async: true

  alias Ehos.Dev.Parts

  @moduletag evidence: "D-258"
  @moduletag :tmp_dir

  @pages ~w(docs/ARCHITECTURE.md
            docs/architecture/cross-cutting/network.md
            docs/architecture/cross-cutting/threat-model.md
            docs/architecture/authority/enforcement-points.md)

  setup %{tmp_dir: dir} do
    write_roles(dir, ~s("governance" => :governance, "mcp" => :mcp))
    for page <- @pages, do: write(dir, page, "The governance plane and the\nMCP server.\n")
    :ok
  end

  test "pages that name every role hold", %{tmp_dir: dir} do
    assert Parts.problems(dir) == []
  end

  test "a summary page that leaves a role out is reported, with the page and the part", %{
    tmp_dir: dir
  } do
    write(dir, "docs/architecture/cross-cutting/network.md", "The governance plane.\n")

    assert Parts.problems(dir) == [
             "docs/architecture/cross-cutting/network.md does not name the MCP server, a role of " <>
               "EHOS's image (lib/ehos/role.ex): say there what the part does, reaches or refuses"
           ]
  end

  test "a link's address and a comment do not name a part", %{tmp_dir: dir} do
    write(dir, "docs/ARCHITECTURE.md", """
    The governance plane <!-- the MCP server --> and [assistants](mcp server.md).
    """)

    assert ["docs/ARCHITECTURE.md does not name the MCP server" <> _rest] = Parts.problems(dir)
  end

  test "another product's operator does not name EHOS's", %{tmp_dir: dir} do
    write_roles(dir, ~s("operator" => :operator))
    for page <- @pages, do: write(dir, page, "The operator and CloudNativePG's operator.\n")
    assert Parts.problems(dir) == []

    write(dir, "docs/architecture/cross-cutting/network.md", "CloudNativePG's\noperator.\n")

    assert ["docs/architecture/cross-cutting/network.md does not name the operator" <> _rest] =
             Parts.problems(dir)
  end

  test "a role with no name here is reported", %{tmp_dir: dir} do
    write_roles(dir, ~s("governance" => :governance, "scheduler" => :scheduler))

    assert Parts.problems(dir) == [
             "lib/ehos/role.ex has the role scheduler, which Ehos.Dev.Parts has no name for: " <>
               "add the word the glossary gives it"
           ]
  end

  test "a source that no longer lists the roles is reported, not passed", %{tmp_dir: dir} do
    unread = ["lib/ehos/role.ex has no @roles map whose keys are the roles' names"]

    write(dir, "lib/ehos/role.ex", "defmodule Ehos.Role do\n  @roles ~w(governance)\nend\n")
    assert Parts.problems(dir) == unread

    File.rm!(Path.join(dir, "lib/ehos/role.ex"))
    assert Parts.problems(dir) == unread
  end

  test "this repository's summary pages name every role" do
    assert Parts.problems() == []
  end

  defp write_roles(dir, pairs) do
    write(dir, "lib/ehos/role.ex", "defmodule Ehos.Role do\n  @roles %{#{pairs}}\nend\n")
  end

  defp write(dir, path, text) do
    path = Path.join(dir, path)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, text)
  end
end
