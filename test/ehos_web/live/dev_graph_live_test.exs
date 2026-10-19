defmodule EhosWeb.DevGraphLiveTest do
  # D-123: the console serves its pages under `default-src 'self'`, so the graph canvas it draws
  # with must set no style attribute and carry no inline script or style, as eh_os_contract_graph's
  # own tests hold for it; this holds it for the version EHOS pins, rendered by EHOS (#691).
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  test "the canvas draws a domain and a landscape with nothing the content security policy forbids",
       %{conn: conn} do
    {:ok, view, _html} = live_isolated(conn, EhosWeb.DevGraphLive)

    assert has_element?(view, "#dev-graph-domain-canvas")
    assert has_element?(view, "#dev-graph-landscape-canvas")

    document = view |> render() |> LazyHTML.from_fragment()

    assert document |> LazyHTML.query("[style]") |> Enum.to_list() == []
    assert document |> LazyHTML.query("script, style") |> Enum.to_list() == []
    assert document |> LazyHTML.query("[phx-hook=EhOsContractGraph]") |> Enum.count() == 2
  end
end
