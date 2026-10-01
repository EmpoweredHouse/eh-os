defmodule EhosWeb.DesignSystemTest do
  # D-42: the console is styled from a copy of the EmpoweredHouse design system, refreshed from
  # Claude Design and never edited by hand, and loads nothing from another origin.
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures

  @moduletag evidence: "D-42"

  @root Path.expand("../..", __DIR__)
  @copy Path.join(@root, "assets/vendor/empoweredhouse/colors_and_type.css")
  @chart_copy Path.join(@root, "deploy/charts/ehos/files/unavailable/colors_and_type.css")
  @source Path.join(@root, "assets/vendor/empoweredhouse/SOURCE.md")
  @console Path.join(@root, "assets/css/app.css")
  @fonts Path.join(@root, "priv/static/fonts")

  # The custom properties a stylesheet defines: `--name:` at the start of a declaration.
  defp defined_properties(css) do
    ~r/(?:^|[;{\s])(--[a-z0-9-]+)\s*:/
    |> Regex.scan(css, capture: :all_but_first)
    |> List.flatten()
    |> MapSet.new()
  end

  test "the copy is the file SOURCE.md records, so it has not been edited by hand" do
    [recorded] =
      Regex.run(~r/SHA-256 as committed \| `([0-9a-f]{64})`/, File.read!(@source),
        capture: :all_but_first
      )

    actual = :crypto.hash(:sha256, File.read!(@copy)) |> Base.encode16(case: :lower)

    assert actual == recorded,
           "assets/vendor/empoweredhouse/colors_and_type.css differs from what SOURCE.md records. " <>
             "Refresh it from Claude Design and update SOURCE.md, rather than editing it."
  end

  test "git keeps the copy's bytes as they are, so its hash holds on every checkout" do
    attributes = @root |> Path.join(".gitattributes") |> File.read!() |> String.split("\n")

    assert "assets/vendor/empoweredhouse/colors_and_type.css -text" in attributes
    assert "deploy/charts/ehos/files/unavailable/colors_and_type.css -text" in attributes
  end

  # A chart is packaged alone, so the page for when EHOS is unavailable carries its own copy.
  test "the chart's copy, inlined in the page for when EHOS is unavailable, is the same file" do
    assert File.read!(@chart_copy) == File.read!(@copy),
           "deploy/charts/ehos/files/unavailable/colors_and_type.css differs from the design " <>
             "system's copy. Copy assets/vendor/empoweredhouse/colors_and_type.css over it."
  end

  test "neither the copy nor the console's styles name another origin" do
    for path <- [@copy, @console], css = File.read!(path) do
      refute css =~ ~r/url\(\s*["']?(?:[a-z]+:)?\/\//i, "#{path} loads a url from another origin"

      refute css =~ ~r/@import\s+(?:url\()?\s*["']?(?:[a-z]+:)?\/\//i,
             "#{path} imports from another origin"
    end
  end

  test "the console's styles refer to the design system's tokens and never redefine one" do
    copy = @copy |> File.read!() |> defined_properties()
    console = @console |> File.read!() |> defined_properties()

    assert MapSet.size(copy) > 50
    assert MapSet.intersection(copy, console) |> Enum.sort() == []
  end

  test "every font the console's styles name is served from the console's own paths", %{
    conn: conn
  } do
    urls =
      ~r/url\("(\/fonts\/[^"]+)"\)/
      |> Regex.scan(File.read!(@console), capture: :all_but_first)
      |> List.flatten()

    assert length(urls) == 8

    for url <- urls do
      response = get(conn, url)
      assert response.status == 200, "#{url} is not served"
      assert ["font/woff2" <> _] = get_resp_header(response, "content-type")
    end

    assert File.exists?(Path.join(@fonts, "OFL-albert-sans.txt"))
    assert File.exists?(Path.join(@fonts, "OFL-jetbrains-mono.txt"))
  end

  test "the page loads its styles from its own origin and offers the three themes", %{conn: conn} do
    document = conn |> get(~p"/") |> html_response(200) |> LazyHTML.from_document()

    for link <- LazyHTML.query(document, "link[rel=stylesheet]") do
      assert [href] = LazyHTML.attribute(link, "href")
      assert String.starts_with?(href, "/"), "a stylesheet from #{href}"
    end

    for theme <- ~w(system light dark) do
      assert LazyHTML.query(document, "#theme-toggle [data-phx-theme=#{theme}]") |> Enum.count() ==
               1
    end
  end

  test "the sidebar marks the page being viewed, and only that page", %{conn: conn} do
    {:ok, view, _html} = conn |> log_in_person(person_fixture()) |> live(~p"/credentials")

    assert has_element?(view, "#nav-credentials[aria-current=page]")
    refute has_element?(view, "#nav-my-roles[aria-current]")
  end
end
