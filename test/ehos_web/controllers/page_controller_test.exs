defmodule EhosWeb.PageControllerTest do
  use EhosWeb.ConnCase, async: true

  test "GET / serves the EHOS home page", %{conn: conn} do
    conn = get(conn, ~p"/")

    assert html_response(conn, 200) =~ "Software your company owns"
  end

  test "GET / forbids scripts and frames from any other origin", %{conn: conn} do
    conn = get(conn, ~p"/")

    [policy] = get_resp_header(conn, "content-security-policy")
    assert policy =~ "default-src 'self'"
    assert policy =~ "frame-ancestors 'none'"
    refute policy =~ "unsafe-inline"
  end
end
