defmodule EhosWeb.DesignSystemTest do
  # D-72: the console is styled from the ehos_design package, whose own tests check its tokens, its
  # fonts and its layer. These check what the console does with it: the page loads its stylesheet
  # and fonts from the console's own origin, and offers the three themes.
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  @moduletag evidence: "D-72"

  @root Path.expand("../..", __DIR__)
  @package Path.join(@root, "deps/ehos_design/packages/ehos_design/priv/css")
  @tokens Path.join(@package, "colors_and_type.css")
  @layer Path.join(@package, "ehos_design.css")
  @console Path.join(@root, "assets/css/app.css")
  @app_js Path.join(@root, "assets/js/app.js")

  # The custom properties a stylesheet defines: `--name:` at the start of a declaration.
  defp defined_properties(css) do
    ~r/(?:^|[;{\s])(--[a-z0-9-]+)\s*:/
    |> Regex.scan(css, capture: :all_but_first)
    |> List.flatten()
    |> MapSet.new()
  end

  # The package's own tests check its files too, but a raised version must not reach the console
  # with a font or an import from another origin, which the Content-Security-Policy would block.
  test "neither the console's styles nor the package's name another origin, and the console redefines no token" do
    # Read when the test runs, not when it compiles: a raised package brings its own.
    components = @package |> Path.join("components/*.css") |> Path.wildcard()
    assert components != []

    for path <- [@console, @layer, @tokens | components] do
      css = File.read!(path)

      refute css =~ ~r/url\(\s*["']?(?:[a-z]+:)?\/\//i, "#{path} loads a url from another origin"

      refute css =~ ~r/@import\s+(?:url\()?\s*["']?(?:[a-z]+:)?\/\//i,
             "#{path} imports from another origin"
    end

    console = File.read!(@console)

    tokens = @tokens |> File.read!() |> defined_properties()

    assert MapSet.size(tokens) > 50
    assert MapSet.intersection(tokens, defined_properties(console)) |> Enum.sort() == []
  end

  test "every font the design system names is served from the console's own origin", %{conn: conn} do
    urls =
      ~r/url\("(\/ehos_design\/fonts\/[^"]+)"\)/
      |> Regex.scan(File.read!(@layer), capture: :all_but_first)
      |> List.flatten()

    assert length(urls) == 8

    for url <- urls do
      response = get(conn, url)
      assert response.status == 200, "#{url} is not served"
      assert ["font/woff2" <> _] = get_resp_header(response, "content-type")
      assert get_resp_header(response, "cache-control") == ["public, max-age=86400"]
    end
  end

  describe "the EmpoweredHouse icon (D-157)" do
    @describetag evidence: "D-157"

    @icons %{
      {"icon", "/ehos_design/icons/favicon.ico"} => "image/vnd.microsoft.icon",
      {"icon", "/ehos_design/icons/favicon.svg"} => "image/svg+xml",
      {"apple-touch-icon", "/ehos_design/icons/apple-touch-icon.png"} => "image/png"
    }

    test "the root layout links the three icons, once each, and no other", %{conn: conn} do
      document = conn |> get(~p"/") |> html_response(200) |> LazyHTML.from_document()

      links =
        for link <- LazyHTML.query(document, "link[rel=icon], link[rel=apple-touch-icon]") do
          {link |> LazyHTML.attribute("rel") |> hd(), link |> LazyHTML.attribute("href") |> hd()}
        end

      assert Enum.sort(links) == @icons |> Map.keys() |> Enum.sort()
    end

    test "each icon is served from the console's origin, and no page can run in it", %{conn: conn} do
      for {{_rel, url}, type} <- @icons do
        response = get(conn, url)

        assert response.status == 200, "#{url} is not served"
        assert [^type <> _] = get_resp_header(response, "content-type")
        assert get_resp_header(response, "x-content-type-options") == ["nosniff"]

        assert get_resp_header(response, "content-security-policy") ==
                 [
                   "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'; sandbox"
                 ]
      end
    end

    test "the console no longer serves Phoenix's icon at /favicon.ico", %{conn: conn} do
      refute File.exists?(Path.join(@root, "priv/static/favicon.ico"))
      refute "favicon.ico" in EhosWeb.static_paths()
      assert get(conn, "/favicon.ico").status == 404
    end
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

  test "the menu marks the link of the page being viewed, and only that link", %{conn: conn} do
    registrar = person_fixture()
    bind_role(registrar, "ehos.application_administrator")
    {:ok, view, _html} = conn |> log_in_person(registrar) |> live(~p"/ehos-yaml")

    # D-223: the check of an ehos.yaml is a page of Applications.
    assert has_element?(view, "#nav-applications[aria-current=page]")
    refute has_element?(view, "#nav-home[aria-current]")
  end

  # D-86: the role picker chooses only through the design system's hook; without it in the
  # LiveSocket, no role can be chosen in a browser, though every LiveView test still passes.
  test "the console's script gives the LiveSocket the design system's hooks" do
    js = File.read!(@app_js)

    assert js =~ ~s|import {hooks as designHooks} from "phoenix-colocated/ehos_design"|
    assert js =~ ~r/hooks:\s*\{[^}]*\.\.\.designHooks/
  end
end
